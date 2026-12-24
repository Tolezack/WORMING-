mod app;
mod input;
mod model;
mod recorder;
mod retroarch;
mod runtime;
mod solver;
mod vision;

fn main() -> eframe::Result<()> {
    let options = eframe::NativeOptions {
        viewport: eframe::egui::ViewportBuilder::default()
            .with_inner_size([1180.0, 760.0])
            .with_min_inner_size([900.0, 600.0]),
        ..Default::default()
    };

    eframe::run_native(
        "WORMING TAS",
        options,
        Box::new(|_creation_context| Ok(Box::new(app::TasApp::new()))),
    )
}
