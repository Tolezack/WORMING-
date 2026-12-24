use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::time::Duration;

#[derive(
    Clone, Copy, Debug, Deserialize, Serialize, PartialEq, Eq, PartialOrd, Ord, Hash,
)]
#[serde(rename_all = "snake_case")]
pub enum TasKey {
    Up,
    Down,
    Left,
    Right,
    A,
    B,
    X,
    Y,
    L,
    R,
    Start,
    Select,
}

impl TasKey {
    pub fn label(self) -> &'static str {
        match self {
            TasKey::Up => "↑",
            TasKey::Down => "↓",
            TasKey::Left => "←",
            TasKey::Right => "→",
            TasKey::A => "A",
            TasKey::B => "B",
            TasKey::X => "X",
            TasKey::Y => "Y",
            TasKey::L => "L",
            TasKey::R => "R",
            TasKey::Start => "Start",
            TasKey::Select => "Select",
        }
    }
}

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
pub struct FrameInput {
    pub held: BTreeSet<TasKey>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct TasMacro {
    pub schema_version: u32,
    pub name: String,
    pub fps: u32,
    pub frames: Vec<FrameInput>,
}

impl Default for TasMacro {
    fn default() -> Self {
        Self::new("Nova TAS", 60)
    }
}

impl TasMacro {
    pub fn new(name: impl Into<String>, fps: u32) -> Self {
        Self {
            schema_version: 1,
            name: name.into(),
            fps: fps.clamp(1, 240),
            frames: Vec::new(),
        }
    }

    pub fn append_segment(&mut self, held: &[TasKey], count: usize) {
        let state = FrameInput {
            held: held.iter().copied().collect(),
        };
        self.frames.extend(std::iter::repeat(state).take(count.min(60_000)));
    }

    pub fn from_timed_events(
        name: impl Into<String>,
        fps: u32,
        mut events: Vec<TimedKeyEvent>,
    ) -> Self {
        let fps = fps.clamp(1, 240);
        events.sort_by_key(|event| event.elapsed);
        if events.is_empty() {
            return Self::new(name, fps);
        }

        let frame_of = |elapsed: Duration| {
            (elapsed.as_secs_f64() * f64::from(fps)).floor() as usize
        };
        let last_frame = events
            .iter()
            .map(|event| frame_of(event.elapsed))
            .max()
            .unwrap_or(0)
            .min(10_000_000);

        let mut frames = Vec::with_capacity(last_frame + 1);
        let mut held = BTreeSet::new();
        let mut event_index = 0;

        for frame_index in 0..=last_frame {
            while event_index < events.len()
                && frame_of(events[event_index].elapsed) <= frame_index
            {
                let event = &events[event_index];
                if event.pressed {
                    held.insert(event.key);
                } else {
                    held.remove(&event.key);
                }
                event_index += 1;
            }
            frames.push(FrameInput {
                held: held.clone(),
            });
        }

        Self {
            schema_version: 1,
            name: name.into(),
            fps,
            frames,
        }
    }

    pub fn duration_seconds(&self) -> f64 {
        self.frames.len() as f64 / f64::from(self.fps.max(1))
    }

    pub fn validate(&self) -> anyhow::Result<()> {
        anyhow::ensure!(self.schema_version == 1, "Versão de TAS não suportada");
        anyhow::ensure!(self.fps > 0 && self.fps <= 240, "FPS inválido");
        anyhow::ensure!(self.frames.len() <= 10_000_000, "Macro grande demais");
        Ok(())
    }
}

#[derive(Clone, Debug)]
pub struct TimedKeyEvent {
    pub key: TasKey,
    pub pressed: bool,
    pub elapsed: Duration,
}
