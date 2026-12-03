//! Fork policy regressions, run against the same generated Rust tree as the app.
use crate::{Error, Limit, Limits};

#[test]
fn parser_allocation_ceiling_is_preserved() {
  assert_eq!(Limits::default().max_parse_bytes, 13_031_466);
}

#[test]
fn canvas_memory_ceiling_does_not_scale_with_area() {
  use crate::renderer::frame::budget::canvas_size;
  assert_eq!(canvas_size(720, 720), Ok(720 * 720));
  assert_eq!(canvas_size(2000, 2000), Err(Error::LimitExceeded(Limit::RenderMemory)));
  assert_eq!(canvas_size(8192, 8192), Err(Error::LimitExceeded(Limit::RenderMemory)));
}

#[test]
fn parser_work_limit_rejects_unknown_payload_before_model_allocation() {
  let json = format!(r#"{{"w":32,"h":32,"fr":60,"ip":0,"op":2,"ignored":"{}","layers":[]}}"#, "x".repeat(2048));
  let limits = Limits { max_parse_work: 1024, ..Limits::default() };
  assert!(matches!(crate::Composition::parse(json.as_bytes(), &limits), Err(Error::LimitExceeded(Limit::ParseWork))));
  assert!(crate::Composition::parse(json.as_bytes(), &Limits::default()).is_ok());
}

#[test]
fn parser_work_budget_is_shared_across_deferred_cursor_forks() {
  use crate::composition::json::Cursor;
  let cursor = Cursor::new(b"", 128);
  cursor.resource_limits(&Limits { max_parse_work: 10, ..Limits::default() });
  let fork = cursor.fork_at(0);
  assert!(cursor.work(6).is_ok());
  assert!(fork.work(4).is_ok());
  assert_eq!(fork.work(1), Err(Error::LimitExceeded(Limit::ParseWork)));
  assert_eq!(cursor.status(), Err(Error::LimitExceeded(Limit::ParseWork)));
}

/// One frame of a gradient-heavy composition, shaped like the Telegram stickers
/// that stayed blank on 4_194_304 work units (2026-12-02: 140-320 gradient fills
/// each, 1.0-1.8x that budget, a few milliseconds of real rendering). Every fill
/// has its own stops, so each costs one gradient LUT build on the first frame.
fn gradient_heavy_json(fills: usize) -> String {
  let mut shapes = alloc::vec![r#"{"ty":"rc","p":{"a":0,"k":[8,8]},"s":{"a":0,"k":[8,8]},"r":{"a":0,"k":0}}"#.to_string()];
  for i in 0..fills {
    let tint = (i as f32 + 1.0) / (fills as f32 + 1.0);
    shapes.push(format!(
      r#"{{"ty":"gf","o":{{"a":0,"k":100}},"r":1,"t":1,"s":{{"a":0,"k":[4,8]}},"e":{{"a":0,"k":[12,8]}},"g":{{"p":4,"k":{{"a":0,"k":[0,1,0,0,0.33,0,1,0,0.66,0,0,1,1,1,1,{tint}]}}}}}}"#
    ));
  }
  format!(
    r#"{{"v":"5.5.2","w":16,"h":16,"fr":60,"ip":0,"op":2,"layers":[{{"ty":4,"ind":1,"ip":0,"op":2,"st":0,"ks":{{"o":{{"a":0,"k":100}},"r":{{"a":0,"k":0}},"p":{{"a":0,"k":[0,0]}},"a":{{"a":0,"k":[0,0]}},"s":{{"a":0,"k":[100,100]}}}},"shapes":[{}]}}]}}"#,
    shapes.join(",")
  )
}

#[test]
fn gradient_heavy_sticker_frame_fits_the_render_work_budget() {
  use crate::renderer::frame::renderer::GRADIENT_LUT_SIZE;
  // 17 stop floats per fill: 1024 * 18 work units for each LUT, ~7.4M in all,
  // as much as the heaviest sticker measured.
  let fills = 400;
  assert!(fills * GRADIENT_LUT_SIZE * 18 > 4_194_304);
  let json = gradient_heavy_json(fills);
  let comp = crate::Composition::parse(json.as_bytes(), &Limits::default()).expect("parses");
  let mut renderer = crate::CPURenderer::new(comp);
  let mut pixels = alloc::vec![0u32; 64 * 64];
  assert_eq!(renderer.render(0.0, &mut pixels, 64, 64, crate::RenderOptions::default()), Ok(()));
}

#[test]
fn render_work_budget_stays_bounded() {
  assert_eq!(Limits::default().max_render_work, 32 << 20);
}
