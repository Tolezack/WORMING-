use anyhow::{anyhow, Context, Result};
use chrono::Local;
use image::{imageops, GrayImage};
use std::path::{Path, PathBuf};
use std::process::Command;
use xcap::Monitor;

#[derive(Clone, Debug, Default)]
pub struct VisionReport {
    pub width: u32,
    pub height: u32,
    pub difference_hash: String,
    pub average_luma: f32,
    pub edge_strength: f32,
    pub color_entropy: f32,
    pub ocr_text: String,
    pub goal_found: bool,
    pub image_path: String,
}

impl VisionReport {
    pub fn score(&self) -> f32 {
        if self.goal_found {
            return 1_000_000.0 + self.edge_strength + self.color_entropy;
        }
        self.edge_strength * 0.65 + self.color_entropy * 3.0 + self.average_luma * 0.02
    }
}

pub fn default_capture_path() -> PathBuf {
    let base = dirs::picture_dir()
        .unwrap_or_else(std::env::temp_dir)
        .join("WORMING-TAS");
    let _ = std::fs::create_dir_all(&base);
    base.join(format!("capture-{}.png", Local::now().format("%Y%m%d-%H%M%S%.3f")))
}

pub fn capture_and_analyze(path: &Path) -> Result<VisionReport> {
    let monitors = Monitor::all().context("Não foi possível listar os monitores")?;
    let monitor = monitors.into_iter().next().ok_or_else(|| anyhow!("Nenhum monitor disponível para captura"))?;
    let frame = monitor.capture_image().context("Falha ao capturar a tela")?;

    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    frame.save(path).with_context(|| format!("Falha ao salvar captura em {}", path.display()))?;

    let gray = imageops::grayscale(&frame);
    let (average_luma, edge_strength, color_entropy, difference_hash) = analyze_pixels(&gray);
    let ocr_text = run_ocr(path);
    let normalized = ocr_text.to_ascii_uppercase();
    let goal_found = [
        "YOU WIN",
        "VICTORY",
        "GAME CLEAR",
        "STAGE CLEAR",
        "LEVEL COMPLETE",
        "STAGE COMPLETE",
        "CONGRATULATIONS",
        "YOU BEAT",
        "GAME COMPLETE",
    ]
    .iter()
    .any(|phrase| normalized.contains(phrase));

    Ok(VisionReport {
        width: frame.width(),
        height: frame.height(),
        difference_hash,
        average_luma,
        edge_strength,
        color_entropy,
        ocr_text,
        goal_found,
        image_path: path.display().to_string(),
    })
}

fn analyze_pixels(gray: &GrayImage) -> (f32, f32, f32, String) {
    let width = gray.width();
    let height = gray.height();
    if width == 0 || height == 0 {
        return (0.0, 0.0, 0.0, String::new());
    }

    let sample = imageops::resize(gray, 9, 8, imageops::FilterType::Triangle);
    let mut hash = 0_u64;
    for y in 0..8 {
        for x in 0..8 {
            let left = sample.get_pixel(x, y).0[0];
            let right = sample.get_pixel(x + 1, y).0[0];
            if left > right {
                hash |= 1_u64 << (y * 8 + x);
            }
        }
    }

    let mut histogram = [0_u64; 16];
    let mut luma_sum = 0_u64;
    let mut edge_sum = 0_u64;
    let mut edge_count = 0_u64;
    for pixel in gray.pixels() {
        let value = u64::from(pixel.0[0]);
        luma_sum += value;
        histogram[(value / 16).min(15) as usize] += 1;
    }
    for y in 0..height {
        for x in 0..width {
            let current = i16::from(gray.get_pixel(x, y).0[0]);
            if x + 1 < width {
                edge_sum += (current - i16::from(gray.get_pixel(x + 1, y).0[0])).unsigned_abs() as u64;
                edge_count += 1;
            }
            if y + 1 < height {
                edge_sum += (current - i16::from(gray.get_pixel(x, y + 1).0[0])).unsigned_abs() as u64;
                edge_count += 1;
            }
        }
    }

    let pixels = (width as u64 * height as u64).max(1) as f32;
    let entropy = histogram
        .iter()
        .filter(|count| **count > 0)
        .map(|count| {
            let probability = *count as f32 / pixels;
            -probability * probability.log2()
        })
        .sum::<f32>();

    (
        luma_sum as f32 / pixels,
        if edge_count == 0 { 0.0 } else { edge_sum as f32 / edge_count as f32 },
        entropy,
        format!("{hash:016X}"),
    )
}

fn run_ocr(path: &Path) -> String {
    match Command::new("tesseract")
        .arg(path)
        .arg("stdout")
        .arg("--psm")
        .arg("6")
        .output()
    {
        Ok(output) if output.status.success() => String::from_utf8_lossy(&output.stdout).trim().to_string(),
        Ok(_) => "OCR indisponível: o Tesseract não conseguiu ler a captura.".to_string(),
        Err(_) => "OCR não instalado. Instale o pacote tesseract para detectar textos de vitória.".to_string(),
    }
}
