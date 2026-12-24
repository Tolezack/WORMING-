use crate::model::{TasKey, TimedKeyEvent};
use crossbeam_channel::{unbounded, Receiver, Sender};
use rdev::{listen, Event, EventType, Key};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Instant;

pub enum RecorderMessage {
    Event(TimedKeyEvent),
    Failed(String),
}

pub type RecordClock = Arc<Mutex<Option<Instant>>>;

pub fn start_listener() -> (RecordClock, Receiver<RecorderMessage>) {
    let clock: RecordClock = Arc::new(Mutex::new(None));
    let listener_clock = Arc::clone(&clock);
    let (sender, receiver) = unbounded::<RecorderMessage>();

    thread::Builder::new()
        .name("worming-input-recorder".to_string())
        .spawn(move || {
            let event_sender: Sender<RecorderMessage> = sender.clone();
            let result = listen(move |event: Event| {
                let (key, pressed) = match event.event_type {
                    EventType::KeyPress(key) => (key, true),
                    EventType::KeyRelease(key) => (key, false),
                    _ => return,
                };

                let Some(mapped) = map_key(key) else {
                    return;
                };

                let start = match listener_clock.lock() {
                    Ok(guard) => *guard,
                    Err(_) => None,
                };
                if let Some(start) = start {
                    let elapsed = Instant::now().saturating_duration_since(start);
                    let _ = event_sender.send(RecorderMessage::Event(TimedKeyEvent {
                        key: mapped,
                        pressed,
                        elapsed,
                    }));
                }
            });

            if let Err(error) = result {
                let _ = sender.send(RecorderMessage::Failed(format!(
                    "Captura global de teclado indisponível: {error:?}"
                )));
            }
        })
        .expect("não foi possível iniciar a thread de gravação");

    (clock, receiver)
}

fn map_key(key: Key) -> Option<TasKey> {
    match key {
        Key::UpArrow => Some(TasKey::Up),
        Key::DownArrow => Some(TasKey::Down),
        Key::LeftArrow => Some(TasKey::Left),
        Key::RightArrow => Some(TasKey::Right),
        Key::KeyX => Some(TasKey::A),
        Key::KeyZ => Some(TasKey::B),
        Key::KeyS => Some(TasKey::X),
        Key::KeyA => Some(TasKey::Y),
        Key::KeyQ => Some(TasKey::L),
        Key::KeyW => Some(TasKey::R),
        Key::Return => Some(TasKey::Start),
        Key::ShiftRight => Some(TasKey::Select),
        _ => None,
    }
}
