///|
/// 渠道配置骨架（从 templates.mbt 拆出，全注释，不写真实凭据）。
///
/// 真值来自 `preset` 的渠道适配器列表：主渠道 Milky，备选 QQ 官方 Bot / OneBot 11。
pub fn channel_seed_yaml() -> String {
  @preset.channel_seed_yaml()
}
