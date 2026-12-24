use crate::model::TasKey;
use anyhow::{Context, Result};
use enigo::{Direction, Enigo, Key, Keyboard, Settings};
use std::collections::BTreeSet;

pub struct KeyInjector {
    enigo: Enigo,
}

impl KeyInjector {
    pub fn new() -> Result<Self> {
        let enigo = Enigo::new(&Settings::default())
            .map_err(|error| anyhow::anyhow!("Não foi possível iniciar o controle de teclado: {error}"))?;
        Ok(Self { enigo })
    }

    fn map_key(key: TasKey) -> Key {
        match key {
            TasKey::Up => Key::UpArrow,
            TasKey::Down => Key::DownArrow,
            TasKey::Left => Key::LeftArrow,
            TasKey::Right => Key::RightArrow,
            TasKey::A => Key::Unicode('x'),
            TasKey::B => Key::Unicode('z'),
            TasKey::X => Key::Unicode('s'),
            TasKey::Y => Key::Unicode('a'),
            TasKey::L => Key::Unicode('q'),
            TasKey::R => Key::Unicode('w'),
            TasKey::Start => Key::Return,
            TasKey::Select => Key::RShift,
        }
    }

    pub fn set_held(
        &mut self,
        previous: &BTreeSet<TasKey>,
        next: &BTreeSet<TasKey>,
    ) -> Result<()> {
        for key in previous.difference(next) {
            self.enigo
                .key(Self::map_key(*key), Direction::Release)
                .context("Falha ao soltar tecla")?;
        }
        for key in next.difference(previous) {
            self.enigo
                .key(Self::map_key(*key), Direction::Press)
                .context("Falha ao pressionar tecla")?;
        }
        Ok(())
    }

    pub fn release_all(&mut self, held: &BTreeSet<TasKey>) {
        for key in held {
            let _ = self.enigo.key(Self::map_key(*key), Direction::Release);
        }
    }
}
