use crate::input::KeyInjector;
use crate::model::{TasKey, TasMacro};
use crate::retroarch::RetroArchClient;
use crate::solver::{self, SolverConfig};
use crate::vision::{self, VisionReport};
use anyhow::{anyhow, Context, Result};
use crossbeam_channel::{unbounded, Receiver, Sender};
use std::collections::BTreeSet;
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc,
};
use std::thread;
use std::time::Duration;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PlaybackMode {
    FrameStep,
    Turbo,
}

pub enum RuntimeEvent {
    Connected { version: String, status: String },
    Log(String),
    Error(String),
    PlaybackProgress { current: usize, total: usize },
    PlaybackFinished,
    Stopped,
    Vision(VisionReport),
    Memory(String),
    SolverProgress { generation: usize, total: usize, best_score: f32 },
    SolverFinished { best_macro: TasMacro, score: f32, goal_found: bool, evaluations: usize },
}

enum RuntimeCommand {
    Connect { host: String, port: u16 },
    RetroCommand { host: String, port: u16, command: String },
    ReadMemory { host: String, port: u16, address: u32, size: usize },
    AnalyzeScreen,
    Playback { host: String, port: u16, macro_data: TasMacro, mode: PlaybackMode },
    Search { host: String, port: u16, config: SolverConfig },
}

pub struct RuntimeHandle {
    sender: Sender<RuntimeCommand>,
    events: Receiver<RuntimeEvent>,
    stop_flag: Arc<AtomicBool>,
}

impl RuntimeHandle {
    pub fn new() -> Self {
        let (sender, receiver) = unbounded();
        let (event_sender, events) = unbounded();
        let stop_flag = Arc::new(AtomicBool::new(false));
        let worker_stop = Arc::clone(&stop_flag);

        thread::Builder::new()
            .name("worming-tas-runtime".to_string())
            .spawn(move || worker_loop(receiver, event_sender, worker_stop))
            .expect("não foi possível iniciar o runtime TAS");

        Self { sender, events, stop_flag }
    }

    pub fn events(&self) -> &Receiver<RuntimeEvent> {
        &self.events
    }

    pub fn connect(&self, host: String, port: u16) {
        let _ = self.sender.send(RuntimeCommand::Connect { host, port });
    }

    pub fn retro_command(&self, host: String, port: u16, command: &str) {
        let _ = self.sender.send(RuntimeCommand::RetroCommand { host, port, command: command.to_string() });
    }

    pub fn read_memory(&self, host: String, port: u16, address: u32, size: usize) {
        let _ = self.sender.send(RuntimeCommand::ReadMemory { host, port, address, size });
    }

    pub fn analyze_screen(&self) {
        let _ = self.sender.send(RuntimeCommand::AnalyzeScreen);
    }

    pub fn play(&self, host: String, port: u16, macro_data: TasMacro, mode: PlaybackMode) {
        self.stop_flag.store(false, Ordering::SeqCst);
        let _ = self.sender.send(RuntimeCommand::Playback { host, port, macro_data, mode });
    }

    pub fn search(&self, host: String, port: u16, config: SolverConfig) {
        self.stop_flag.store(false, Ordering::SeqCst);
        let _ = self.sender.send(RuntimeCommand::Search { host, port, config });
    }

    pub fn stop(&self) {
        self.stop_flag.store(true, Ordering::SeqCst);
    }
}

impl Default for RuntimeHandle {
    fn default() -> Self {
        Self::new()
    }
}

fn worker_loop(receiver: Receiver<RuntimeCommand>, events: Sender<RuntimeEvent>, stop_flag: Arc<AtomicBool>) {
    while let Ok(command) = receiver.recv() {
        let result = match command {
            RuntimeCommand::Connect { host, port } => connect_and_report(&host, port, &events),
            RuntimeCommand::RetroCommand { host, port, command } => with_client(&host, port, |client| {
                client.send(&command)?;
                let _ = events.send(RuntimeEvent::Log(format!("Comando enviado: {command}")));
                Ok(())
            }),
            RuntimeCommand::ReadMemory { host, port, address, size } => with_client(&host, port, |client| {
                let data = client.read_memory(address, size)?;
                let _ = events.send(RuntimeEvent::Memory(data));
                Ok(())
            }),
            RuntimeCommand::AnalyzeScreen => {
                let path = vision::default_capture_path();
                match vision::capture_and_analyze(&path) {
                    Ok(report) => {
                        let _ = events.send(RuntimeEvent::Vision(report));
                        Ok(())
                    }
                    Err(error) => Err(error),
                }
            }
            RuntimeCommand::Playback { host, port, macro_data, mode } => {
                playback(&host, port, &macro_data, mode, &events, &stop_flag)
            }
            RuntimeCommand::Search { host, port, config } => {
                run_search(&host, port, config, &events, &stop_flag)
            }
        };

        if let Err(error) = result {
            if stop_flag.load(Ordering::SeqCst) {
                let _ = events.send(RuntimeEvent::Stopped);
            } else {
                let _ = events.send(RuntimeEvent::Error(format!("{error:#}")));
            }
        }
    }
}

fn connect_and_report(host: &str, port: u16, events: &Sender<RuntimeEvent>) -> Result<()> {
    let client = RetroArchClient::connect(host, port)?;
    let version = client.request("VERSION")?;
    let status = client.status().unwrap_or_else(|error| format!("Status indisponível: {error}"));
    let _ = events.send(RuntimeEvent::Connected { version, status });
    Ok(())
}

fn with_client<F>(host: &str, port: u16, operation: F) -> Result<()>
where
    F: FnOnce(&RetroArchClient) -> Result<()>,
{
    let client = RetroArchClient::connect(host, port)?;
    operation(&client)
}

fn ensure_paused(client: &RetroArchClient) -> Result<()> {
    let status = client.status()?;
    if status.contains("PLAYING") {
        client.send("PAUSE_TOGGLE")?;
        thread::sleep(Duration::from_millis(80));
    }
    Ok(())
}

fn ensure_running(client: &RetroArchClient) -> Result<()> {
    let status = client.status()?;
    if status.contains("PAUSED") {
        client.send("PAUSE_TOGGLE")?;
        thread::sleep(Duration::from_millis(50));
    }
    Ok(())
}

fn playback(
    host: &str,
    port: u16,
    macro_data: &TasMacro,
    mode: PlaybackMode,
    events: &Sender<RuntimeEvent>,
    stop_flag: &AtomicBool,
) -> Result<()> {
    macro_data.validate()?;
    anyhow::ensure!(!macro_data.frames.is_empty(), "A macro está vazia");

    let client = RetroArchClient::connect(host, port)?;
    let mut injector = KeyInjector::new()?;
    let mut held = BTreeSet::<TasKey>::new();

    match mode {
        PlaybackMode::FrameStep => ensure_paused(&client)?,
        PlaybackMode::Turbo => {
            ensure_running(&client)?;
            client.send("FAST_FORWARD")?;
            thread::sleep(Duration::from_millis(30));
        }
    }

    let total = macro_data.frames.len();
    let frame_delay = Duration::from_secs_f64(1.0 / f64::from(macro_data.fps.max(1)) / 12.0);

    for (index, frame) in macro_data.frames.iter().enumerate() {
        if stop_flag.load(Ordering::SeqCst) {
            break;
        }
        injector.set_held(&held, &frame.held)?;
        held = frame.held.clone();

        match mode {
            PlaybackMode::FrameStep => {
                client.send("FRAMEADVANCE")?;
                thread::sleep(Duration::from_micros(1800));
            }
            PlaybackMode::Turbo => thread::sleep(frame_delay),
        }

        if index % 30 == 0 || index + 1 == total {
            let _ = events.send(RuntimeEvent::PlaybackProgress { current: index + 1, total });
        }
    }

    injector.release_all(&held);
    if mode == PlaybackMode::Turbo {
        let _ = client.send("FAST_FORWARD");
    }

    if stop_flag.load(Ordering::SeqCst) {
        let _ = events.send(RuntimeEvent::Stopped);
    } else {
        let _ = events.send(RuntimeEvent::PlaybackFinished);
    }
    Ok(())
}

fn run_search(
    host: &str,
    port: u16,
    mut config: SolverConfig,
    events: &Sender<RuntimeEvent>,
    stop_flag: &AtomicBool,
) -> Result<()> {
    config.sanitize();
    let client = RetroArchClient::connect(host, port)?;
    ensure_paused(&client)?;
    client.send("SAVE_STATE")?;
    thread::sleep(Duration::from_millis(350));

    let mut injector = KeyInjector::new()?;
    let capture_path = std::env::temp_dir().join("worming-tas-agent-frame.png");

    let result = solver::search(
        config,
        |candidate| {
            if stop_flag.load(Ordering::SeqCst) {
                return Err(anyhow!("Busca interrompida pelo usuário"));
            }
            client.send("LOAD_STATE")?;
            thread::sleep(Duration::from_millis(90));
            let mut held = BTreeSet::new();

            for (index, frame) in candidate.frames.iter().enumerate() {
                if stop_flag.load(Ordering::SeqCst) {
                    injector.release_all(&held);
                    return Err(anyhow!("Busca interrompida pelo usuário"));
                }
                injector.set_held(&held, &frame.held)?;
                held = frame.held.clone();
                client.send("FRAMEADVANCE")?;
                if index % 12 == 11 {
                    thread::sleep(Duration::from_millis(8));
                }
            }

            injector.release_all(&held);
            thread::sleep(Duration::from_millis(35));
            let report = vision::capture_and_analyze(&capture_path)?;
            Ok(report.score())
        },
        |generation, total, best_score| {
            let _ = events.send(RuntimeEvent::SolverProgress { generation, total, best_score });
        },
    );

    match result {
        Ok(result) => {
            let _ = events.send(RuntimeEvent::SolverFinished {
                best_macro: result.best_macro,
                score: result.score,
                goal_found: result.goal_found,
                evaluations: result.evaluations,
            });
            Ok(())
        }
        Err(error) if stop_flag.load(Ordering::SeqCst) => {
            let _ = events.send(RuntimeEvent::Stopped);
            Err(error)
        }
        Err(error) => Err(error),
    }
}
