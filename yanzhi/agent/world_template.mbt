///|
/// 默认世界模板（与 SPEC-yanzhi-agent 的 Project Structure 对应，从 templates.mbt 拆出）。
///
/// `world.yml` 写成 `world` 插件 `parse_world` 可直接解析的 JSON 形式，
/// 模板真值来自 `preset` 的整合包默认世界模板，避免组装器与预设各写一份。
pub fn world_template_json() -> Json {
  @preset.default_world_template()
}
