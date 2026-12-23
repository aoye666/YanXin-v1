///|
/// E6 上下文治理的 trait 注入点（spec 上下文治理 6）：
/// 压缩策略 / 上下文注入器 / 重排器都可以被插件实现替换，不锁死默认实现。
///
/// 三个 trait 都只描述「拿输入 → 给输出」的纯决策，不碰存储与网络：
/// - `CompressionStrategy`：决定压哪段旧消息（摘要与落库仍由 `loop` 统一做）；
/// - `ContextInjector`：在固定注入之后、历史之前追加 system 消息；
/// - `Reranker`：重排相关记忆的先后顺序（不改变条目内容）。

///|
/// 一次自动压缩的计划：要摘要的 `[from_seq, to_seq]` 区间与对应的消息。
pub struct CompressionPlan {
  pub from_seq : Int32
  pub to_seq : Int32
  pub messages : Array[Message]
}

///|
/// 构造一个压缩计划（插件实现 `CompressionStrategy` 时用）。
pub fn CompressionPlan::new(
  from_seq : Int32,
  to_seq : Int32,
  messages : Array[Message],
) -> CompressionPlan {
  { from_seq, to_seq, messages, }
}

///|
/// 压缩策略注入点：给定当前可见历史与预算，返回这次要压缩的旧消息；
/// `None` 表示这轮不压缩。
///
/// `visible` 是「未被生效压缩覆盖」的 `(seq, message)`，按时间升序；
/// `context_tokens` 是含已有摘要在内的 token 估算。
pub(open) trait CompressionStrategy {
  fn plan(
    Self,
    visible : Array[(Int32, Message)],
    context_tokens : Int32,
    threshold_tokens : Int32,
    keep_recent : Int32,
  ) -> CompressionPlan?
}

///|
/// 默认压缩策略：上下文 token 估算超过阈值时，把最近 `keep_recent` 条以外的
/// 旧消息整段压掉。
pub struct ThresholdCompressionStrategy {}

///|
pub fn ThresholdCompressionStrategy::new() -> ThresholdCompressionStrategy {
  ThresholdCompressionStrategy::{ }
}

///|
/// 默认压缩策略对象（`loop` 没有收到 `strategy~` 时用它）。
pub fn default_compression_strategy() -> &CompressionStrategy {
  ThresholdCompressionStrategy::{ } as &CompressionStrategy
}

///|
/// 默认压缩计划的纯函数实现（默认策略与直接调用方共用同一套规则）。
pub fn default_compression_plan(
  visible : Array[(Int32, Message)],
  context_tokens : Int32,
  threshold_tokens : Int32,
  keep_recent : Int32,
) -> CompressionPlan? {
  if threshold_tokens <= 0 || context_tokens <= threshold_tokens {
    return None
  }
  let keep = if keep_recent > 0 { keep_recent } else { 0 }
  if visible.length() <= keep + 1 {
    return None
  }
  let old_count = visible.length() - keep
  let old : Array[Message] = []
  for i in 0..<old_count {
    old.push(visible[i].1)
  }
  Some({
    from_seq: visible[0].0,
    to_seq: visible[old_count - 1].0,
    messages: old,
  })
}

///|
impl CompressionStrategy for ThresholdCompressionStrategy with fn plan(
  _self,
  visible,
  context_tokens,
  threshold_tokens,
  keep_recent,
) {
  default_compression_plan(visible, context_tokens, threshold_tokens, keep_recent)
}

///|
/// 上下文注入器：在固定注入（人格 / 模式 / 记忆）之后、历史之前插入额外的
/// system 消息（例如世界状态、群公告、插件提供的背景）。
pub(open) trait ContextInjector {
  fn inject(Self, input : ContextInput) -> Array[Message]
}

///|
/// 默认注入器：什么都不加。
pub struct NoopInjector {}

///|
impl ContextInjector for NoopInjector with fn inject(_self, _input) {
  let empty : Array[Message] = []
  empty
}

///|
/// 重排器：重排召回的记忆消息（保持内容不变）。
pub(open) trait Reranker {
  fn rerank(Self, messages : Array[Message]) -> Array[Message]
}

///|
/// 默认重排器：保持原顺序。
pub struct KeepOrderReranker {}

///|
impl Reranker for KeepOrderReranker with fn rerank(_self, messages) {
  messages
}
