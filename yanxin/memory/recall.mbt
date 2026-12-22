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
/// | 私聊 / 世界 | ✅ | ❌ | ✅ |
/// | 群聊 | ❌ | ✅（本群桶） | ❌ |
///
/// 私聊内容**不能**主动出现在群里；群聊内容也不会跨群（桶已经隔离）。
fn visible(scene : RecallScene, visibility : Visibility) -> Bool {
  match scene {
    Direct => visibility is (Private | World)
    GroupChat => visibility is Group
  }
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
    Some((current, _)) => if relevance > current { table[id] = (relevance, source) }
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
  let rows = db.query_rows(fts_sql) catch {
    _ => []
  }
  for row in rows {
    put_candidate(table, row.get_int(0), FTS_RELEVANCE, FullText)
  }
}

///|
/// 关键词降级候选：只在本桶内 `LIKE`（避免全表扫描）。
fn keyword_candidates(
  db : @storage.Db,
  bucket_id : String,
  query : String,
  table : Map[Int64, (Double, RecallSource)],
) -> Unit raise MemoryError {
  if query == "" {
    return
  }
  let like_sql = "SELECT id FROM memories WHERE bucket_id = '" +
    escape_sql(bucket_id) +
    "' AND deleted_at IS NULL AND content LIKE '%" +
    escape_sql(query) +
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
  let stored = load_embeddings(db, request.embedding_model) catch {
    _ => []
  }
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
  if request.use_fts {
    fts_candidates(db, request.query, table)
  }
  if request.use_vector {
    vector_candidates(db, request, table)
  }
  // 降级：主路径没命中才用关键词（避免把 LIKE 当主召回用）。
  if table.length() == 0 {
    keyword_candidates(db, request.bucket.id(), request.query, table)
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
    // 只在本桶内（FTS 与向量都是全局索引，必须按桶过滤）
    if value.bucket_id() != request.bucket.id() {
      continue
    }
    if !visible(request.scene, value.visibility()) {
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
