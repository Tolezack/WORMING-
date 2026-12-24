use crate::model::{TasKey, TasMacro, TimedKeyEvent};
use crate::recorder::{self, RecorderMessage};
use crate::runtime::{PlaybackMode, RuntimeEvent, RuntimeHandle};
use crate::solver::SolverConfig;
use crate::vision::VisionReport;
use crossbeam_channel::Receiver;
use eframe::egui;
use std::collections::VecDeque;
use std::time::Instant;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Tab {
    Control,
    Editor,
    Vision,
    Memory,
    Agent,
}

pub struct TasApp {
    runtime: RuntimeHandle,
    recorder_clock: recorder::RecordClock,
    recorder_events: Receiver<RecorderMessage>,
    recorded_events: Vec<TimedKeyEvent>,
    recording: bool,

    tab: Tab,
    host: String,
    port: String,
    connected: bool,
    game_status: String,
    status_line: String,
    logs: VecDeque<String>,

    macro_data: TasMacro,
    macro_path: String,
    segment_frames: usize,
    capture_report: Option<VisionReport>,

    memory_address: String,
    memory_size: String,
    memory_result: String,

    agent_population: usize,
    agent_generations: usize,
    agent_frames: usize,
    agent_generation: usize,
    agent_best_score: f32,
    agent_running: bool,
}

impl TasApp {
    pub fn new() -> Self {
        let (recorder_clock, recorder_events) = recorder::start_listener();
        Self {
            runtime: RuntimeHandle::new(),
            recorder_clock,
            recorder_events,
            recorded_events: Vec::new(),
            recording: false,
            tab: Tab::Control,
            host: "127.0.0.1".to_string(),
            port: "55355".to_string(),
            connected: false,
            game_status: "Desconectado".to_string(),
            status_line: "Configure o RetroArch para começar.".to_string(),
            logs: VecDeque::new(),
            macro_data: TasMacro::default(),
            macro_path: "worming_run.tas.json".to_string(),
            segment_frames: 60,
            capture_report: None,
            memory_address: "8000".to_string(),
            memory_size: "32".to_string(),
            memory_result: String::new(),
            agent_population: 8,
            agent_generations: 5,
            agent_frames: 180,
            agent_generation: 0,
            agent_best_score: 0.0,
            agent_running: false,
        }
    }

    fn port_value(&self) -> Option<u16> {
        self.port.trim().parse::<u16>().ok()
    }

    fn endpoint_ready(&self) -> Option<(String, u16)> {
        self.port_value()
            .map(|port| (self.host.trim().to_string(), port))
            .filter(|(host, _)| !host.is_empty())
    }

    fn push_log(&mut self, message: impl Into<String>) {
        self.logs.push_front(message.into());
        while self.logs.len() > 80 {
            self.logs.pop_back();
        }
    }

    fn drain_recorder(&mut self) {
        while let Ok(message) = self.recorder_events.try_recv() {
            match message {
                RecorderMessage::Event(event) if self.recording => self.recorded_events.push(event),
                RecorderMessage::Failed(message) => self.push_log(message),
                RecorderMessage::Event(_) => {}
            }
        }
    }

    fn drain_runtime(&mut self) {
        while let Ok(event) = self.runtime.events().try_recv() {
            match event {
                RuntimeEvent::Connected { version, status } => {
                    self.connected = true;
                    self.game_status = status.clone();
                    self.status_line = format!("RetroArch {version} conectado");
                    self.push_log(format!("Conectado: {status}"));
                }
                RuntimeEvent::Log(message) => self.push_log(message),
                RuntimeEvent::Error(message) => {
                    self.status_line = "Ocorreu um erro.".to_string();
                    self.push_log(format!("ERRO: {message}"));
                    self.agent_running = false;
                }
                RuntimeEvent::PlaybackProgress { current, total } => {
                    self.status_line = format!("Reproduzindo TAS: {current}/{total} quadros");
                }
                RuntimeEvent::PlaybackFinished => {
                    self.status_line = "Reprodução concluída.".to_string();
                    self.push_log("Reprodução TAS concluída.");
                }
                RuntimeEvent::Stopped => {
                    self.agent_running = false;
                    self.status_line = "Operação interrompida.".to_string();
                    self.push_log("Operação interrompida pelo usuário.");
                }
                RuntimeEvent::Vision(report) => {
                    self.status_line = format!(
                        "Captura analisada: {}×{} | hash {}",
                        report.width, report.height, report.difference_hash
                    );
                    self.push_log(format!("Captura salva em {}", report.image_path));
                    self.capture_report = Some(report);
                }
                RuntimeEvent::Memory(data) => {
                    self.memory_result = data;
                    self.status_line = "Leitura de memória recebida.".to_string();
                }
                RuntimeEvent::SolverProgress { generation, total, best_score } => {
                    self.agent_generation = generation;
                    self.agent_best_score = best_score;
                    self.status_line = format!("Agente: geração {generation}/{total} · score {best_score:.2}");
                }
                RuntimeEvent::SolverFinished { best_macro, score, goal_found, evaluations } => {
                    self.macro_data = best_macro;
                    self.macro_path = "worming_agent_best.tas.json".to_string();
                    self.agent_running = false;
                    self.agent_best_score = score;
                    self.status_line = if goal_found {
                        "Texto de vitória detectado na captura do agente.".to_string()
                    } else {
                        "Busca encerrada; melhor tentativa carregada no editor.".to_string()
                    };
                    self.push_log(format!(
                        "Agente encerrou: {evaluations} avaliações, score {score:.2}, vitória detectada={goal_found}"
                    ));
                }
            }
        }
    }

    fn start_recording(&mut self) {
        self.recorded_events.clear();
        if let Ok(mut clock) = self.recorder_clock.lock() {
            *clock = Some(Instant::now());
        }
        self.recording = true;
        self.status_line = "Gravando entradas globais. Foque a janela do jogo e jogue normalmente.".to_string();
        self.push_log("Gravação iniciada.");
    }

    fn stop_recording(&mut self) {
        if let Ok(mut clock) = self.recorder_clock.lock() {
            *clock = None;
        }
        self.recording = false;
        self.macro_data = TasMacro::from_timed_events(
            "Gravação WORMING",
            self.macro_data.fps,
            std::mem::take(&mut self.recorded_events),
        );
        self.status_line = format!("Gravação finalizada: {} quadros.", self.macro_data.frames.len());
        self.push_log(self.status_line.clone());
    }

    fn save_macro(&mut self) {
        let result = serde_json::to_string_pretty(&self.macro_data)
            .map_err(anyhow::Error::from)
            .and_then(|json| std::fs::write(self.macro_path.trim(), json).map_err(anyhow::Error::from));

        match result {
            Ok(()) => {
                self.status_line = format!("TAS salvo em {}", self.macro_path);
                self.push_log(self.status_line.clone());
            }
            Err(error) => self.push_log(format!("Falha ao salvar TAS: {error}")),
        }
    }

    fn load_macro(&mut self) {
        let result = std::fs::read_to_string(self.macro_path.trim())
            .map_err(anyhow::Error::from)
            .and_then(|contents| serde_json::from_str::<TasMacro>(&contents).map_err(anyhow::Error::from))
            .and_then(|macro_data| {
                macro_data.validate()?;
                Ok(macro_data)
            });

        match result {
            Ok(macro_data) => {
                self.macro_data = macro_data;
                self.status_line = format!(
                    "TAS carregado: {} quadros, {:.2}s.",
                    self.macro_data.frames.len(),
                    self.macro_data.duration_seconds()
                );
            }
            Err(error) => self.push_log(format!("Falha ao carregar TAS: {error}")),
        }
    }

    fn send_retro_command(&mut self, command: &str) {
        if let Some((host, port)) = self.endpoint_ready() {
            if command == "GET_STATUS" {
                self.runtime.connect(host, port);
            } else {
                self.runtime.retro_command(host, port, command);
            }
        } else {
            self.push_log("Host ou porta inválidos.");
        }
    }

    fn start_playback(&mut self, mode: PlaybackMode) {
        if let Some((host, port)) = self.endpoint_ready() {
            if self.macro_data.frames.is_empty() {
                self.push_log("A macro está vazia.");
                return;
            }
            self.runtime.play(host, port, self.macro_data.clone(), mode);
            self.status_line = "Preparando reprodução...".to_string();
        }
    }

    fn start_agent(&mut self) {
        if let Some((host, port)) = self.endpoint_ready() {
            let mut config = SolverConfig {
                population: self.agent_population,
                generations: self.agent_generations,
                frames: self.agent_frames,
                segment_frames: 12,
            };
            config.sanitize();
            self.agent_population = config.population;
            self.agent_generations = config.generations;
            self.agent_frames = config.frames;
            self.agent_generation = 0;
            self.agent_best_score = 0.0;
            self.agent_running = true;
            self.runtime.search(host, port, config);
            self.status_line = "Agente iniciado. Salvando estado-base...".to_string();
        }
    }

    fn draw_top_bar(&mut self, ui: &mut egui::Ui) {
        ui.horizontal(|ui| {
            ui.heading("WORMING");
            ui.label(egui::RichText::new("TAS LAB").strong().color(egui::Color32::from_rgb(65, 210, 180)));
            ui.separator();
            for (tab, label) in [
                (Tab::Control, "Controle"),
                (Tab::Editor, "TAS / Editor"),
                (Tab::Vision, "Visão"),
                (Tab::Memory, "Memória"),
                (Tab::Agent, "Agente"),
            ] {
                if ui.selectable_label(self.tab == tab, label).clicked() {
                    self.tab = tab;
                }
            }
            ui.separator();
            let (badge, color) = if self.connected {
                ("CONECTADO", egui::Color32::from_rgb(80, 205, 135))
            } else {
                ("OFFLINE", egui::Color32::GRAY)
            };
            ui.label(egui::RichText::new(badge).strong().color(color));
        });
    }

    fn draw_control(&mut self, ui: &mut egui::Ui) {
        ui.heading("Conexão com o emulador");
        ui.horizontal(|ui| {
            ui.label("Host");
            ui.add(egui::TextEdit::singleline(&mut self.host).desired_width(180.0));
            ui.label("Porta UDP");
            ui.add(egui::TextEdit::singleline(&mut self.port).desired_width(90.0));
            if ui.button("Conectar / testar").clicked() {
                if let Some((host, port)) = self.endpoint_ready() {
                    self.runtime.connect(host, port);
                    self.status_line = "Testando a interface UDP...".to_string();
                } else {
                    self.push_log("Endereço ou porta inválidos.");
                }
            }
            if ui.button("Atualizar status").clicked() {
                self.send_retro_command("GET_STATUS");
            }
        });

        ui.add_space(8.0);
        egui::Frame::group(ui.style()).show(ui, |ui| {
            ui.label("Status do jogo");
            ui.label(egui::RichText::new(&self.game_status).monospace());
            ui.label(&self.status_line);
        });

        ui.add_space(12.0);
        ui.heading("Transporte de quadros");
        ui.horizontal_wrapped(|ui| {
            if ui.button("Pausar / continuar").clicked() {
                self.send_retro_command("PAUSE_TOGGLE");
            }
            if ui.button("Avançar 1 quadro").clicked() {
                self.send_retro_command("FRAMEADVANCE");
            }
            if ui.button("Salvar estado").clicked() {
                self.send_retro_command("SAVE_STATE");
            }
            if ui.button("Carregar estado").clicked() {
                self.send_retro_command("LOAD_STATE");
            }
            if ui.button("Resetar jogo").clicked() {
                self.send_retro_command("RESET");
            }
            if ui.button("Fast-forward").clicked() {
                self.send_retro_command("FAST_FORWARD");
            }
        });

        ui.add_space(12.0);
        ui.heading("Como habilitar");
        ui.label("No RetroArch, abra Settings → Network e habilite Network Commands.");
        ui.label("Ou coloque network_cmd_enable = \"true\" e network_cmd_port = \"55355\" no retroarch.cfg.");
        ui.label("O jogo precisa estar carregado. O avanço de quadro exige o conteúdo pausado.");
        ui.add_space(12.0);
        ui.separator();
        ui.label("Atividade recente");
        egui::ScrollArea::vertical().max_height(190.0).show(ui, |ui| {
            for line in self.logs.iter().take(12) {
                ui.label(egui::RichText::new(line).small().monospace());
            }
        });
    }

    fn draw_editor(&mut self, ui: &mut egui::Ui) {
        ui.heading("Editor de TAS");
        ui.horizontal(|ui| {
            ui.label("Nome");
            ui.add(egui::TextEdit::singleline(&mut self.macro_data.name).desired_width(220.0));
            ui.label("FPS");
            ui.add(egui::Slider::new(&mut self.macro_data.fps, 1..=240).show_value(true));
        });
        ui.horizontal(|ui| {
            ui.label("Arquivo");
            ui.add(egui::TextEdit::singleline(&mut self.macro_path).desired_width(350.0));
            if ui.button("Salvar JSON").clicked() {
                self.save_macro();
            }
            if ui.button("Carregar JSON").clicked() {
                self.load_macro();
            }
        });

        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label("Duração de segmento (quadros)");
            ui.add(egui::Slider::new(&mut self.segment_frames, 1..=600));
            if ui.button("Adicionar espera").clicked() {
                self.macro_data.append_segment(&[], self.segment_frames);
            }
            if ui.button("←").clicked() {
                self.macro_data.append_segment(&[TasKey::Left], self.segment_frames);
            }
            if ui.button("→").clicked() {
                self.macro_data.append_segment(&[TasKey::Right], self.segment_frames);
            }
            if ui.button("A").clicked() {
                self.macro_data.append_segment(&[TasKey::A], self.segment_frames);
            }
            if ui.button("B").clicked() {
                self.macro_data.append_segment(&[TasKey::B], self.segment_frames);
            }
        });

        ui.horizontal(|ui| {
            if !self.recording {
                if ui.button("● Gravar teclado").clicked() {
                    self.start_recording();
                }
            } else if ui.button("■ Parar gravação").clicked() {
                self.stop_recording();
            }
            if ui.button("Limpar macro").clicked() {
                self.macro_data.frames.clear();
            }
            if ui.button("▶ Reproduzir frame-step").clicked() {
                self.start_playback(PlaybackMode::FrameStep);
            }
            if ui.button("⚡ Reproduzir turbo").clicked() {
                self.start_playback(PlaybackMode::Turbo);
            }
            if ui.button("Parar execução").clicked() {
                self.runtime.stop();
            }
        });

        ui.add_space(8.0);
        ui.label(format!(
            "{} quadros · {:.2} segundos · {} FPS",
            self.macro_data.frames.len(),
            self.macro_data.duration_seconds(),
            self.macro_data.fps
        ));
        egui::ScrollArea::horizontal().max_height(130.0).show(ui, |ui| {
            ui.horizontal(|ui| {
                for (index, frame) in self.macro_data.frames.iter().take(500).enumerate() {
                    let label = if frame.held.is_empty() {
                        "·".to_string()
                    } else {
                        frame.held.iter().map(|key| key.label()).collect::<Vec<_>>().join("")
                    };
                    ui.vertical(|ui| {
                        ui.label(egui::RichText::new(label).monospace().small());
                        ui.label(egui::RichText::new(index.to_string()).weak().small());
                    });
                }
            });
        });
        ui.label("A gravação global funciona melhor em sessão X11. Foque a janela do jogo antes de começar.");
        ui.label("Bindings padrão: setas = direções; X/Z/S/A = A/B/X/Y; Q/W = L/R; Enter = Start; Shift direito = Select.");
    }

    fn draw_vision(&mut self, ui: &mut egui::Ui) {
        ui.heading("Análise visual da tela");
        ui.label("Captura o primeiro monitor, calcula hash perceptual, brilho, bordas e distribuição de cores. Tesseract é opcional.");
        if ui.button("Capturar e analisar agora").clicked() {
            self.runtime.analyze_screen();
            self.status_line = "Capturando tela...".to_string();
        }

        if let Some(report) = &self.capture_report {
            ui.separator();
            egui::Grid::new("vision_metrics").num_columns(2).show(ui, |ui| {
                ui.label("Resolução");
                ui.label(format!("{} × {}", report.width, report.height));
                ui.end_row();
                ui.label("dHash");
                ui.monospace(&report.difference_hash);
                ui.end_row();
                ui.label("Brilho médio");
                ui.label(format!("{:.2}/255", report.average_luma));
                ui.end_row();
                ui.label("Intensidade de bordas");
                ui.label(format!("{:.3}", report.edge_strength));
                ui.end_row();
                ui.label("Entropia de cor");
                ui.label(format!("{:.3}", report.color_entropy));
                ui.end_row();
                ui.label("Detecção de vitória");
                ui.label(if report.goal_found { "Texto de vitória encontrado" } else { "Não detectada" });
                ui.end_row();
                ui.label("Arquivo");
                ui.label(&report.image_path);
                ui.end_row();
            });
            ui.add_space(8.0);
            ui.label("Texto reconhecido");
            egui::ScrollArea::vertical().max_height(160.0).show(ui, |ui| {
                ui.label(&report.ocr_text);
            });
        }
    }

    fn draw_memory(&mut self, ui: &mut egui::Ui) {
        ui.heading("Leitura de memória do core");
        ui.label("Depende de um core RetroArch com mapa de memória disponível. O aplicativo só lê memória nesta versão.");
        ui.horizontal(|ui| {
            ui.label("Endereço hexadecimal");
            ui.add(egui::TextEdit::singleline(&mut self.memory_address).desired_width(120.0));
            ui.label("Bytes");
            ui.add(egui::TextEdit::singleline(&mut self.memory_size).desired_width(70.0));
            if ui.button("Ler memória").clicked() {
                let address = self.memory_address.trim().trim_start_matches("0x");
                let size = self.memory_size.trim().parse::<usize>().unwrap_or(32).clamp(1, 4096);
                match u32::from_str_radix(address, 16) {
                    Ok(address) => {
                        if let Some((host, port)) = self.endpoint_ready() {
                            self.runtime.read_memory(host, port, address, size);
                            self.memory_result = "Lendo...".to_string();
                        }
                    }
                    Err(_) => self.memory_result = "Endereço hexadecimal inválido.".to_string(),
                }
            }
        });
        ui.add_space(8.0);
        egui::Frame::group(ui.style()).show(ui, |ui| {
            ui.label("Resposta do RetroArch");
            ui.add(
                egui::TextEdit::multiline(&mut self.memory_result)
                    .font(egui::TextStyle::Monospace)
                    .desired_rows(8)
                    .desired_width(f32::INFINITY),
            );
        });
        ui.label("A interface de memória pode retornar erro quando o core não expõe uma região legível.");
    }

    fn draw_agent(&mut self, ui: &mut egui::Ui) {
        ui.heading("Agente de busca evolutiva");
        ui.label("Gera sequências, restaura o save state, testa cada tentativa e pontua a imagem resultante.");
        ui.label("A detecção de vitória procura frases comuns via Tesseract. Sem OCR, o agente usa apenas heurísticas visuais.");
        ui.add_space(8.0);
        ui.horizontal(|ui| {
            ui.label("População");
            ui.add(egui::Slider::new(&mut self.agent_population, 4..=24));
            ui.label("Gerações");
            ui.add(egui::Slider::new(&mut self.agent_generations, 1..=20));
        });
        ui.horizontal(|ui| {
            ui.label("Quadros por tentativa");
            ui.add(egui::Slider::new(&mut self.agent_frames, 30..=600));
        });
        ui.add_space(8.0);
        ui.horizontal(|ui| {
            if !self.agent_running {
                if ui.button("Iniciar busca").clicked() {
                    self.start_agent();
                }
            } else if ui.button("Interromper").clicked() {
                self.runtime.stop();
            }
            if ui.button("Salvar melhor macro").clicked() {
                self.save_macro();
            }
        });
        ui.add_space(8.0);
        ui.label(format!("Geração: {} / {}", self.agent_generation, self.agent_generations));
        ui.add(
            egui::ProgressBar::new(
                (self.agent_generation as f32 / self.agent_generations.max(1) as f32).clamp(0.0, 1.0),
            )
            .show_percentage(),
        );
        ui.label(format!("Melhor score visual: {:.3}", self.agent_best_score));
        ui.separator();
        ui.label("Antes de iniciar:");
        ui.label("1. Carregue o jogo e chegue ao ponto inicial desejado.");
        ui.label("2. Habilite Network Commands no RetroArch.");
        ui.label("3. A busca salva um estado no slot atual e volta a ele antes de cada tentativa.");
        ui.label("4. Configure os controles do RetroArch para os bindings usados pelo editor.");
        ui.add_space(8.0);
        ui.colored_label(
            egui::Color32::from_rgb(235, 180, 85),
            "Importante: busca visual não entende regras arbitrárias nem garante zerar qualquer jogo. Ela encontra sequências promissoras para estados determinísticos; objetivos específicos exigem métricas ou adaptadores próprios.",
        );
    }
}

impl Default for TasApp {
    fn default() -> Self {
        Self::new()
    }
}

impl eframe::App for TasApp {
    fn update(&mut self, context: &egui::Context, _frame: &mut eframe::Frame) {
        context.set_visuals(egui::Visuals::dark());
        self.drain_recorder();
        self.drain_runtime();

        egui::TopBottomPanel::top("top_bar").show(context, |ui| {
            self.draw_top_bar(ui);
        });

        egui::CentralPanel::default().show(context, |ui| {
            egui::ScrollArea::vertical().show(ui, |ui| match self.tab {
                Tab::Control => self.draw_control(ui),
                Tab::Editor => self.draw_editor(ui),
                Tab::Vision => self.draw_vision(ui),
                Tab::Memory => self.draw_memory(ui),
                Tab::Agent => self.draw_agent(ui),
            });
        });

        egui::TopBottomPanel::bottom("status_bar").show(context, |ui| {
            ui.horizontal(|ui| {
                ui.label(egui::RichText::new("WORMING TAS · Linux").weak());
                ui.separator();
                ui.label(&self.status_line);
                if self.recording {
                    ui.separator();
                    ui.colored_label(egui::Color32::LIGHT_RED, "● GRAVANDO");
                }
                if self.agent_running {
                    ui.separator();
                    ui.colored_label(egui::Color32::LIGHT_GREEN, "AGENTE ATIVO");
                }
            });
        });

        context.request_repaint_after(std::time::Duration::from_millis(16));
    }
}
