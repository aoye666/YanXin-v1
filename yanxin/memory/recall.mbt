///|
/// 召回场景（决定可见性过滤）。
pub(all) enum RecallScene {
  /// 私聊 / 世界：Agent 级统一记忆。
  Direct
  /// 群聊：只本群可见。
  GroupChat
}

///|
/// 候选从哪条路径来（便于排障与测试断言）。
pub(all) enum RecallSource {
  /// FTS5 全文命中。
  FullText
  /// 向量余弦命中。
  Vector
  /// 关键词 `LIKE` 降级命中。
  Keyword
}

///|
pub fn RecallSource::to_string(self : RecallSource) -> String {
  match self {
    FullText => "fts"
    Vector => "vector"
    Keyword => "keyword"
  }
}

///|
/// 召回请求。
pub struct RecallRequest {
  bucket : Bucket
  scene : RecallScene
  query : String
  limit : Int32
  max_tokens : Int32
  /// 是否走 FTS5（关掉用于降级验证 / 排障）。
  use_fts : Bool
  /// 是否走向量余弦（没有 embedding 时自然为空）。
  use_vector : Bool
  /// 向量模型（对应 `memory_embeddings.model`）。
  embedding_model : String
  /// 向量候选的最低余弦；低于它不作为候选。
  vector_min_score : Double
  /// 调用方是否为 owner（群主 / Agent 的主人）。
  /// 只有 owner 能走「本群 → 私聊」通道（spec 跨场景可见性）。
  is_owner : Bool
  /// Direct 场景下额外可见的「本群」桶（owner 通道）；空 = 不跨场景。
  owner_groups : Array[Bucket]
}

///|
pub fn RecallRequest::new(
  bucket : Bucket,
  scene : RecallScene,
  query : String,
) -> RecallRequest {
  {
    bucket,
    scene,
    query,
    limit: 10,
    max_tokens: 2000,
    use_fts: true,
    use_vector: true,
    embedding_model: default_embedding_model,
    vector_min_score: 0.5,
    is_owner: false,
    owner_groups: [],
  }
}

///|
pub fn RecallRequest::with_limit(
  self : RecallRequest,
  limit : Int32,
) -> RecallRequest {
  { ..self, limit, }
}

///|
pub fn RecallRequest::with_max_tokens(
  self : RecallRequest,
  max_tokens : Int32,
) -> RecallRequest {
  { ..self, max_tokens, }
}

///|
pub fn RecallRequest::with_fts(
  self : RecallRequest,
  enabled~ : Bool = true,
) -> RecallRequest {
  { ..self, use_fts: enabled, }
}

///|
pub fn RecallRequest::with_vector(
  self : RecallRequest,
  enabled~ : Bool = true,
) -> RecallRequest {
  { ..self, use_vector: enabled, }
}

///|
pub fn RecallRequest::with_embedding_model(
  self : RecallRequest,
  model : String,
) -> RecallRequest {
  { ..self, embedding_model: model, }
}

///|
pub fn RecallRequest::with_vector_min_score(
  self : RecallRequest,
  score : Double,
) -> RecallRequest {
  { ..self, vector_min_score: score, }
}

///|
/// 打开「本群 → 私聊」的 owner 通道。
///
/// `groups` 是本群桶（私有通道里额外允许读取哪些群）；`is_owner = false`
/// 时通道关闭，行为与之前一致。
pub fn RecallRequest::with_owner_channel(
  self : RecallRequest,
  is_owner~ : Bool = true,
  groups~ : Array[Bucket] = [],
) -> RecallRequest {
  { ..self, is_owner, owner_groups: groups, }
}

///|
/// 召回命中。
pub struct RecallHit {
  pub item : MemoryItem
  pub score : Double
  /// 命中路径（FTS / 向量 / 关键词降级）。
  pub source : RecallSource
}

///|
/// trigram 分词器要求查询词 ≥ 3 字符；更短的查询降级为 `LIKE`。
const TRIGRAM_MIN_CHARS : Int32 = 3

///|
/// FTS 命中相关度。
const FTS_RELEVANCE : Double = 1.0

///|
/// 关键词降级命中相关度（无法区分远近，给个固定值）。
const KEYWORD_RELEVANCE : Double = 0.5

///|
/// 时间衰减：`1 / (1 + days_old / 30)`，30 天半衰。
fn decay(now : UInt64, created_at : UInt64) -> Double {
  let ms_per_day = 86_400_000UL
  let age_ms = if now > created_at { now - created_at } else { 0UL }
  let days = age_ms.to_double() / ms_per_day.to_double()
  1.0 / (1.0 + days / 30.0)
}

///|
/// 可见性判定：场景允许哪些 visibility。
///
/// | 场景 \ 可见性 | private | group | world |
/// | --- | --- | --- | --- |
/// | 私聊 / 世界 / 控制台 | ✅ | ❌ | ✅ |
/// | 群聊 | ❌ | ✅（本群桶） | ❌ |
///
/// 私聊内容**不能**主动出现在群里；群聊内容也不会跨群（桶已经隔离）。
/// `Console` 与 `World` 同档：本桶的私聊 / 群聊都可见，但不跨场景。
fn visible(scene : RecallScene, visibility : Visibility) -> Bool {
  match scene {
    Direct => visibility is (Private | World | Console)
    GroupChat => visibility is Group
  }
}

///|
/// 查询改写用的疑问词 / 虚词表（长的在前，避免「我们」被「我」先切掉）。
let query_stopwords : Array[String] = [
  "还记得", "还记得吗", "告诉我", "请问", "帮我", "一下", "什么",
  "怎么", "为什么", "哪个", "哪里", "记得", "知道", "我们", "你们",
  "他们", "我", "你", "他", "她", "的", "了", "是", "吗", "呢", "啊",
  "吧", "和", "与",
]

///|
/// 查询改写：把用户输入拆成关键词 / 实体候选，供召回逐词检索。
///
/// 规则化（不引分词模型）：
/// 1. 去掉疑问词 / 语气词 / 常见虚词，替换成分隔符；
/// 2. 按空白与中英文标点切段；
/// 3. 丢掉 < 2 字符的碎片并去重；
/// 4. 什么都没留下时退回原查询（不把整句丢掉）。
///
/// 例：`"阿澈喜欢什么？"` → `["阿澈喜欢"]`（「什么」去掉、问号变分隔）；
/// `"阿澈，喜欢什么？"` → `["阿澈", "喜欢"]`；
/// `"还记得我喜欢猫吗"` → `["喜欢猫"]`。
///
/// 注意：这里**没有**中文分词 / 命名实体识别，连续片段不会被切成
/// 「实体 + 关键词」。要拆开需要词典或分词模型，V1 不做（记在差距清单 M4）。
pub fn rewrite_query(query : String) -> Array[String] {
  let mut normalized = query
  for stopword in query_stopwords {
    normalized = normalized.replace_all(old=stopword, new=" ")
  }
  for
    separator in [
      "，", ",", "。", ".", "？", "?", "！", "!", "、", "：", ":", "；", ";",
      "\n", "\t", "（", "）", "(", ")", "\"", "'", "“", "”",
    ] {
    normalized = normalized.replace_all(old=separator, new=" ")
  }
  let terms : Array[String] = []
  for piece in normalized.split(" ") {
    let term = piece.trim().to_owned()
    if term.length() >= 2 && !terms.contains(term) {
      terms.push(term)
    }
  }
  if terms.length() == 0 {
    let trimmed = query.trim().to_owned()
    if trimmed != "" {
      terms.push(trimmed)
    }
  }
  terms
}

///|
/// 「本群 → 私聊」的 owner 通道判定（spec 跨场景可见性）。
///
/// 只有同时满足才放行：
/// - 场景是 Direct 且调用方是 owner；
/// - 该记忆来自 owner 指定的本群桶，且 `visibility == Group`；
/// - 它是「owner 相关事实」——成员档案（Profile）与成员关系（Relationship）；
///   群内事件（Event）/ 群档案（Fact）/ 偏好（Preference）不跨场景。
fn owner_channel_allows(
  request : RecallRequest,
  bucket_id : String,
  kind : MemoryKind,
  visibility : Visibility,
) -> Bool {
  guard request.scene is Direct && request.is_owner && visibility is Group else {
    return false
  }
  guard kind is (Profile | Relationship) else { return false }
  for bucket in request.owner_groups {
    if bucket.id() == bucket_id {
      return true
    }
  }
  false
}

///|
/// 本次召回要扫描的桶：本桶，加上 owner 通道放行的本群桶。
fn searchable_buckets(request : RecallRequest) -> Array[String] {
  let ids : Array[String] = [request.bucket.id()]
  if request.scene is Direct && request.is_owner {
    for bucket in request.owner_groups {
      if !ids.contains(bucket.id()) {
        ids.push(bucket.id())
      }
    }
  }
  ids
}

///|
/// 候选表：`memory_id → (相关度, 来源)`；多路径命中取相关度更高者。
fn put_candidate(
  table : Map[Int64, (Double, RecallSource)],
  id : Int64,
  relevance : Double,
  source : RecallSource,
) -> Unit {
  match table.get(id) {
    Some((current, _)) =>
      if relevance > current {
        table[id] = (relevance, source)
      }
    None => table[id] = (relevance, source)
  }
}

///|
/// FTS5 候选：查询过短或 FTS 失败时返回空（调用方降级 `LIKE`）。
fn fts_candidates(
  db : @storage.Db,
  query : String,
  table : Map[Int64, (Double, RecallSource)],
) -> Unit {
  if query.length() < TRIGRAM_MIN_CHARS {
    return
  }
  let escaped = escape_sql(query)
  let fts_sql = "SELECT memory_id FROM memories_fts WHERE memories_fts MATCH '" +
    escaped +
    "'"
  let rows = db.query_rows(fts_sql) catch { _ => [] }
  for row in rows {
    put_candidate(table, row.get_int(0), FTS_RELEVANCE, FullText)
  }
}

///|
/// 关键词降级候选：只在本桶内 `LIKE`（避免全表扫描）。
fn keyword_candidates(
  db : @storage.Db,
  request : RecallRequest,
  terms : Array[String],
  table : Map[Int64, (Double, RecallSource)],
) -> Unit raise MemoryError {
  if request.query == "" {
    return
  }
  for bucket_id in searchable_buckets(request) {
    for term in terms {
      let like_sql = "SELECT id FROM memories WHERE bucket_id = '" +
        escape_sql(bucket_id) +
        "' AND deleted_at IS NULL AND content LIKE '%" +
        escape_sql(term) +
        "%' LIMIT 100"
      let rows = db.query_rows(like_sql) catch {
        @storage.SqliteError::SqliteError(message~) =>
          raise memory_error("召回失败：\{message}")
        _ => raise memory_error("召回失败")
      }
      for row in rows {
        put_candidate(table, row.get_int(0), KEYWORD_RELEVANCE, Keyword)
      }
    }
  }
}

///|
/// 向量候选：查询向量与 `memory_embeddings` 里同模型的向量算余弦，
/// 取 Top-K（`K = max(limit × 3, 20)`）里不低于 `vector_min_score` 的。
///
/// 向量表是全局的，桶 / 可见性过滤在 `recall` 里统一做。
fn vector_candidates(
  db : @storage.Db,
  request : RecallRequest,
  table : Map[Int64, (Double, RecallSource)],
) -> Unit {
  if request.query == "" {
    return
  }
  let stored = load_embeddings(db, request.embedding_model) catch { _ => [] }
  if stored.length() == 0 {
    return
  }
  let query_vector = hash_embedding(request.query)
  let scored : Array[(Int64, Double)] = []
  for (id, vector) in stored {
    let similarity = cosine(query_vector, vector) catch { _ => 0.0 }
    if similarity >= request.vector_min_score {
      scored.push((id, similarity))
    }
  }
  scored.sort_by(fn(a, b) {
    if a.1 > b.1 {
      -1
    } else if a.1 < b.1 {
      1
    } else {
      0
    }
  })
  let top_k = if request.limit * 3 > 20 { request.limit * 3 } else { 20 }
  let mut taken = 0
  for (id, similarity) in scored {
    if taken >= top_k {
      break
    }
    put_candidate(table, id, similarity, Vector)
    taken = taken + 1
  }
}

///|
/// 召回：FTS + 向量 → 降级关键词 → 可见性过滤 → 重排 → 预算裁剪。
///
/// 候选来源（spec 召回策略 2）：
/// - FTS5 `MATCH`（主路径，相关度 1.0）；
/// - 向量余弦 Top-K（有 embedding 时，相关度 = 余弦）；
/// - 两者都没命中时降级 `LIKE`（相关度 0.5）。
///
/// 重排分数：`importance/100 × 时间衰减 × 相关度`。
pub fn recall(
  db : @storage.Db,
  request : RecallRequest,
) -> Array[RecallHit] raise MemoryError {
  let now = @env.now()
  let table : Map[Int64, (Double, RecallSource)] = Map([])
  let terms = rewrite_query(request.query)
  if request.use_fts {
    fts_candidates(db, request.query, table)
  }
  // 查询改写：原句在 FTS 上没有命中时，用拆出来的关键词 / 实体再试
  // （只在主路径空了才改写，保持原句精确匹配的优先级）。
  if table.length() == 0 {
    for term in terms {
      if term != request.query {
        fts_candidates(db, term, table)
      }
    }
  }
  if request.use_vector {
    vector_candidates(db, request, table)
  }
  // 降级：主路径没命中才用关键词（避免把 LIKE 当主召回用）。
  if table.length() == 0 {
    keyword_candidates(db, request, terms, table)
  }
  let hits : Array[RecallHit] = []
  for id, (relevance, source) in table {
    let item = get_memory(db, id) catch { _ => continue }
    guard item is Some(value) else { continue }
    // 已软删除的不召回
    let row = db.query_row(
      "SELECT deleted_at FROM memories WHERE id = " + id.to_string(),
    ) catch {
      _ => None
    }
    match row {
      Some(deleted) => if !deleted.is_null(0) { continue }
      None => continue
    }
    // 只在本桶内（FTS 与向量都是全局索引，必须按桶过滤）；
    // owner 通道允许「本群 → 私聊」的成员档案 / 关系事实跨桶进来。
    let owner_fact = owner_channel_allows(
      request,
      value.bucket_id(),
      value.kind(),
      value.visibility(),
    )
    let same_bucket = value.bucket_id() == request.bucket.id()
    let allowed = (same_bucket || owner_fact) &&
      (visible(request.scene, value.visibility()) || owner_fact)
    if !allowed {
      continue
    }
    let score = value.importance().to_double() /
      100.0 *
      decay(now, value.created_at()) *
      relevance
    hits.push({ item: value, score, source, })
  }
  // 按分数降序（稳定：同分按 id 降序，新的优先）
  hits.sort_by(fn(a, b) {
    if a.score > b.score {
      -1
    } else if a.score < b.score {
      1
    } else if a.item.id() > b.item.id() {
      -1
    } else if a.item.id() < b.item.id() {
      1
    } else {
      0
    }
  })
  // 预算裁剪
  let limited : Array[RecallHit] = []
  let mut used : Int32 = 0
  for hit in hits {
    if limited.length() >= request.limit {
      break
    }
    let cost = @llm-gateway.estimate_tokens(hit.item.content())
    if used + cost > request.max_tokens {
      break
    }
    limited.push(hit)
    used = used + cost
  }
  limited
}
