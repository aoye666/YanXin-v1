///|
/// embedding 错误。
pub(all) suberror EmbeddingError {
  EmbeddingError(message~ : String)
}

///|
fn embedding_error(message : String) -> EmbeddingError {
  EmbeddingError::EmbeddingError(message~)
}

///|
/// 默认向量维度。64 维对个人服务规模足够，且 hash 冲突概率低。
const DEFAULT_DIM : Int32 = 64

///|
/// 默认 embedding 模型标识（对应 `memory_embeddings.model`）。
///
/// 写入时用它存向量，召回时用它取向量；换成真实模型时换这个标识即可
/// （旧向量不会被误用，新向量重新生成）。
pub let default_embedding_model : String = "hash-v1"

///|
/// 写一条记忆后顺手落它的向量（默认 hash embedding）。
///
/// 向量是**加速与补召回**用的，写失败不该让记忆本身写不进去：
/// 失败时召回会退化成 FTS / 关键词（`load_embeddings` 取不到就跳过向量路径）。
pub fn index_embedding(
  db : @storage.Db,
  memory_id : Int64,
  content : String,
  model~ : String = default_embedding_model,
) -> Unit raise EmbeddingError {
  save_embedding(db, memory_id, model, hash_embedding(content))
}

///|
/// 确定性 hash embedding（零依赖，保证可测）。
///
/// 用 FNV-1a（64 位 Int 实现）把每个字符映射到 `dim` 维中的一个桶并累加，
/// 最后 L2 归一化。语义相似度不如真实模型，但**确定性、无外部依赖**，
/// 适合作为默认实现；真实模型通过 `MemoryBackend` provider 替换。
pub fn hash_embedding(
  text : String,
  dim~ : Int32 = DEFAULT_DIM,
) -> Array[Double] {
  guard dim > 0 else { return [] }
  let vector : Array[Double] = []
  for _ in 0..<dim {
    vector.push(0.0)
  }
  let mut h : Int32 = 5381
  for ch in text {
    h = (h * 33) ^ ch.to_int()
    let index = h.abs() % dim
    vector[index] = vector[index] + 1.0
  }
  let mut norm = 0.0
  for value in vector {
    norm = norm + value * value
  }
  if norm > 0.0 {
    let length = norm.sqrt()
    for i in 0..<vector.length() {
      vector[i] = vector[i] / length
    }
  }
  vector
}

///|
/// 余弦相似度：`dot(a, b) / (|a| * |b|)`。
pub fn cosine(
  a : Array[Double],
  b : Array[Double],
) -> Double raise EmbeddingError {
  guard a.length() == b.length() else {
    raise embedding_error(
      "向量维度不匹配：\{a.length()} vs \{b.length()}",
    )
  }
  guard a.length() > 0 else { raise embedding_error("向量不能为空") }
  let mut dot = 0.0
  let mut norm_a = 0.0
  let mut norm_b = 0.0
  for i in 0..<a.length() {
    dot = dot + a[i] * b[i]
    norm_a = norm_a + a[i] * a[i]
    norm_b = norm_b + b[i] * b[i]
  }
  let denom = norm_a.sqrt() * norm_b.sqrt()
  if denom == 0.0 {
    return 0.0
  }
  dot / denom
}

///|
/// 把向量序列化成文本（JSON 数组）。
fn encode_vector(vector : Array[Double]) -> String {
  let items : Array[Json] = []
  for value in vector {
    items.push(Json::number(value))
  }
  Json::array(items).stringify()
}

///|
/// 从文本反序列化向量。
fn decode_vector(text : String) -> Array[Double] raise EmbeddingError {
  let value = @json.parse(text) catch {
    _ => raise embedding_error("向量 JSON 非法")
  }
  match value {
    Array(items) => {
      let vector : Array[Double] = []
      for item in items {
        match item {
          Number(value, ..) => vector.push(value)
          _ => raise embedding_error("向量元素必须是数字")
        }
      }
      vector
    }
    _ => raise embedding_error("向量必须是 JSON 数组")
  }
}

///|
/// 保存一条记忆的向量（覆盖写）。
pub fn save_embedding(
  db : @storage.Db,
  memory_id : Int64,
  model : String,
  vector : Array[Double],
) -> Unit raise EmbeddingError {
  let sql = "INSERT OR REPLACE INTO memory_embeddings (memory_id, model, dim, vector)" +
    " VALUES (" +
    memory_id.to_string() +
    ", '" +
    escape_sql(model) +
    "', " +
    vector.length().to_string() +
    ", '" +
    escape_sql(encode_vector(vector)) +
    "')"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise embedding_error("保存向量失败：\{message}")
    _ => raise embedding_error("保存向量失败")
  }
}

///|
/// 加载某模型下的全部向量（`(memory_id, vector)`）。
pub fn load_embeddings(
  db : @storage.Db,
  model : String,
) -> Array[(Int64, Array[Double])] raise EmbeddingError {
  let sql = "SELECT memory_id, vector FROM memory_embeddings WHERE model = '" +
    escape_sql(model) +
    "'"
  let rows = db.query_rows(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise embedding_error("加载向量失败：\{message}")
    _ => raise embedding_error("加载向量失败")
  }
  let result : Array[(Int64, Array[Double])] = []
  for row in rows {
    let vector = decode_vector(row.get_text(1)) catch { _ => continue }
    result.push((row.get_int(0), vector))
  }
  result
}
