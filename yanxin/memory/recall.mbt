///|
/// 召回场景（决定可见性过滤）。
pub(all) enum RecallScene {
  /// 私聊 / 世界：Agent 级统一记忆。
  Direct
  /// 群聊：只本群可见。
  GroupChat
}

///|
/// 召回请求。
pub struct RecallRequest {
  bucket : Bucket
  scene : RecallScene
  query : String
  limit : Int32
  max_tokens : Int32
}

///|
pub fn RecallRequest::new(
  bucket : Bucket,
  scene : RecallScene,
  query : String,
) -> RecallRequest {
  { bucket, scene, query, limit: 10, max_tokens: 2000, }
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
/// 召回命中。
pub struct RecallHit {
  pub item : MemoryItem
  pub score : Double
}

///|
/// trigram 分词器要求查询词 ≥ 3 字符；更短的查询降级为 `LIKE`。
const TRIGRAM_MIN_CHARS : Int32 = 3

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
/// 用 FTS5 召回候选 `memory_id`；查询过短或 FTS 失败时降级 `LIKE`。
fn candidate_ids(
  db : @storage.Db,
  bucket_id : String,
  query : String,
) -> Array[Int64] raise MemoryError {
  let result : Array[Int64] = []
  if query.length() >= TRIGRAM_MIN_CHARS {
    let escaped = escape_sql(query)
    let fts_sql = "SELECT memory_id FROM memories_fts WHERE memories_fts MATCH '" +
      escaped +
      "'"
    let rows = db.query_rows(fts_sql) catch { _ => [] }
    for row in rows {
      result.push(row.get_int(0))
    }
    if result.length() > 0 {
      return result
    }
  }
  // 降级：LIKE 关键词匹配（只在本桶内，避免全表扫描）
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
    result.push(row.get_int(0))
  }
  result
}

///|
/// 召回：FTS → 降级关键词 → 可见性过滤 → 重排 → 预算裁剪。
///
/// 重排分数：`importance/100 × 时间衰减 × 相关度`，
/// 其中 FTS 命中相关度 = 1.0、LIKE 降级 = 0.5（无法区分远近，给个固定值）。
pub fn recall(
  db : @storage.Db,
  request : RecallRequest,
) -> Array[RecallHit] raise MemoryError {
  let now = @env.now()
  let ids = candidate_ids(db, request.bucket.id(), request.query)
  let hits : Array[RecallHit] = []
  for id in ids {
    let item = get_memory(db, id) catch { _ => continue }
    guard item is Some(value) else { continue }
    // 已软删除的不召回
    let row = db.query_row(
      "SELECT deleted_at FROM memories WHERE id = " + id.to_string(),
    ) catch {
      _ => None
    }
    match row {
      Some(value) => if !value.is_null(0) { continue }
      None => continue
    }
    // 只在本桶内（FTS 是全局索引，必须按桶过滤）
    if value.bucket_id() != request.bucket.id() {
      continue
    }
    if !visible(request.scene, value.visibility()) {
      continue
    }
    let relevance = if request.query.length() >= TRIGRAM_MIN_CHARS {
      1.0
    } else {
      0.5
    }
    let score = value.importance().to_double() /
      100.0 *
      decay(now, value.created_at()) *
      relevance
    hits.push({ item: value, score, })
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
