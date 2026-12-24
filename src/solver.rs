use crate::model::{FrameInput, TasKey, TasMacro};
use anyhow::Result;
use std::collections::BTreeSet;

#[derive(Clone, Debug)]
pub struct SolverConfig {
    pub population: usize,
    pub generations: usize,
    pub frames: usize,
    pub segment_frames: usize,
}

impl Default for SolverConfig {
    fn default() -> Self {
        Self { population: 8, generations: 5, frames: 180, segment_frames: 12 }
    }
}

impl SolverConfig {
    pub fn sanitize(&mut self) {
        self.population = self.population.clamp(4, 32);
        self.generations = self.generations.clamp(1, 30);
        self.frames = self.frames.clamp(30, 1800);
        self.segment_frames = self.segment_frames.clamp(1, 120);
    }
}

#[derive(Clone, Debug)]
pub struct SearchResult {
    pub best_macro: TasMacro,
    pub score: f32,
    pub goal_found: bool,
    pub evaluations: usize,
}

struct FastRng(u64);

impl FastRng {
    fn new() -> Self {
        let seed = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|duration| duration.as_nanos() as u64)
            .unwrap_or(0x574F_524D_494E_47);
        Self(seed ^ 0x9E37_79B9_7F4A_7C15)
    }

    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn index(&mut self, upper: usize) -> usize {
        if upper <= 1 { 0 } else { (self.next() % upper as u64) as usize }
    }
}

fn action(index: usize) -> BTreeSet<TasKey> {
    match index {
        1 => [TasKey::Left].into_iter().collect(),
        2 => [TasKey::Right].into_iter().collect(),
        3 => [TasKey::Up].into_iter().collect(),
        4 => [TasKey::Down].into_iter().collect(),
        5 => [TasKey::A].into_iter().collect(),
        6 => [TasKey::B].into_iter().collect(),
        7 => [TasKey::Right, TasKey::A].into_iter().collect(),
        8 => [TasKey::Left, TasKey::B].into_iter().collect(),
        9 => [TasKey::Up, TasKey::A].into_iter().collect(),
        10 => [TasKey::Right, TasKey::B].into_iter().collect(),
        11 => [TasKey::Start].into_iter().collect(),
        _ => BTreeSet::new(),
    }
}

fn random_genome(config: &SolverConfig, rng: &mut FastRng) -> Vec<FrameInput> {
    let mut frames = Vec::with_capacity(config.frames);
    for start in (0..config.frames).step_by(config.segment_frames) {
        let buttons = action(rng.index(12));
        let count = config.segment_frames.min(config.frames - start);
        frames.extend(std::iter::repeat(FrameInput { held: buttons.clone() }).take(count));
    }
    frames
}

fn mutate(genome: &mut [FrameInput], config: &SolverConfig, rng: &mut FastRng) {
    if genome.is_empty() {
        return;
    }
    let segment_count = genome.len().div_ceil(config.segment_frames);
    let segment = rng.index(segment_count);
    let start = segment * config.segment_frames;
    let end = (start + config.segment_frames).min(genome.len());
    let buttons = action(rng.index(12));
    for frame in &mut genome[start..end] {
        frame.held = buttons.clone();
    }
}

fn crossover(
    first: &[FrameInput],
    second: &[FrameInput],
    config: &SolverConfig,
    rng: &mut FastRng,
) -> Vec<FrameInput> {
    let cut_segments = first.len().div_ceil(config.segment_frames);
    let cut = rng.index(cut_segments.max(1)) * config.segment_frames;
    first.iter().enumerate().map(|(index, frame)| {
        if index < cut { frame.clone() } else { second.get(index).cloned().unwrap_or_else(|| frame.clone()) }
    }).collect()
}

pub fn search<F, P>(
    mut config: SolverConfig,
    mut evaluate: F,
    mut on_generation: P,
) -> Result<SearchResult>
where
    F: FnMut(&TasMacro) -> Result<f32>,
    P: FnMut(usize, usize, f32),
{
    config.sanitize();
    let mut rng = FastRng::new();
    let mut population: Vec<Vec<FrameInput>> = (0..config.population)
        .map(|_| random_genome(&config, &mut rng))
        .collect();
    let mut best_frames = Vec::new();
    let mut best_score = f32::MIN;
    let mut evaluations = 0;

    for generation in 0..config.generations {
        let mut ranked = Vec::with_capacity(population.len());
        for genome in population {
            let candidate = TasMacro {
                schema_version: 1,
                name: format!("WORMING Agent G{} #{}", generation + 1, evaluations + 1),
                fps: 60,
                frames: genome.clone(),
            };
            let score = evaluate(&candidate)?;
            evaluations += 1;
            ranked.push((score, genome));
            if score > best_score {
                best_score = score;
                best_frames = candidate.frames.clone();
            }
            if score >= 1_000_000.0 {
                break;
            }
        }

        ranked.sort_by(|left, right| right.0.total_cmp(&left.0));
        on_generation(generation + 1, config.generations, best_score);
        if best_score >= 1_000_000.0 || generation + 1 == config.generations {
            break;
        }

        let mut next_population = Vec::with_capacity(config.population);
        for (_, genome) in ranked.iter().take(2) {
            next_population.push(genome.clone());
        }
        while next_population.len() < config.population {
            let parent_a = &ranked[rng.index(ranked.len())].1;
            let parent_b = &ranked[rng.index(ranked.len())].1;
            let mut child = crossover(parent_a, parent_b, &config, &mut rng);
            let mutations = 1 + rng.index(3);
            for _ in 0..mutations {
                mutate(&mut child, &config, &mut rng);
            }
            next_population.push(child);
        }
        population = next_population;
    }

    Ok(SearchResult {
        best_macro: TasMacro {
            schema_version: 1,
            name: "WORMING Agent - melhor tentativa".to_string(),
            fps: 60,
            frames: best_frames,
        },
        score: best_score,
        goal_found: best_score >= 1_000_000.0,
        evaluations,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn search_returns_a_macro_with_requested_length() {
        let config = SolverConfig { population: 4, generations: 2, frames: 60, segment_frames: 10 };
        let result = search(config, |_| Ok(1.0), |_, _, _| {}).unwrap();
        assert_eq!(result.best_macro.frames.len(), 60);
        assert_eq!(result.evaluations, 8);
    }

    #[test]
    fn config_is_bounded() {
        let mut config = SolverConfig { population: 1000, generations: 0, frames: 0, segment_frames: 0 };
        config.sanitize();
        assert_eq!(config.population, 32);
        assert_eq!(config.generations, 1);
        assert_eq!(config.frames, 30);
        assert_eq!(config.segment_frames, 1);
    }
}
