///|
/// 本地加密密钥保险库。
///
/// 文件格式：OpenSSL AES-256-GCM 信封，内含一个 JSON 对象（key → secret）。
/// 主密码由 `web-console` 首次启动设置后传入；foundation 不落明文。
pub struct Vault {
  path : String
  password : String
  entries : Map[String, String]
}

///|
fn entries_to_json(entries : Map[String, String]) -> Json {
  let object : Map[String, Json] = Map([])
  for key, value in entries {
    object[key] = Json::string(value)
  }
  Json::object(object)
}

///|
fn json_to_entries(value : Json) -> Map[String, String] raise VaultError {
  match value {
    Object(map) => {
      let out : Map[String, String] = Map([])
      for key, item in map {
        match item {
          String(text) => out[key] = text
          _ => raise vault_error("vault 条目 '\{key}' 不是字符串")
        }
      }
      out
    }
    _ => raise vault_error("vault 内容不是 JSON 对象")
  }
}

///|
async fn Vault::persist(self : Vault) -> Unit raise VaultError {
  let json = entries_to_json(self.entries).stringify()
  let envelope = encrypt(self.password, json)
  @fs.write_file(
    self.path,
    envelope,
    append=false,
    create_mode=@fs.CreateMode::CreateOrTruncate,
    permission=384,
  ) catch {
    _ => raise vault_error("vault 写入失败：\{self.path}")
  }
}

///|
/// 新建保险库：空条目 + 首次写入加密文件。
pub async fn Vault::init(
  path : String,
  password : String,
) -> Vault raise VaultError {
  let vault = { path, password, entries: Map([]), }
  vault.persist()
  vault
}

///|
/// 打开已有保险库；错误密码或损坏文件报错。
pub async fn Vault::unlock(
  path : String,
  password : String,
) -> Vault raise VaultError {
  let data = @fs.read_file(path) catch {
    _ => raise vault_error("vault 不存在或不可读：\{path}")
  }
  let envelope = data.binary()
  let plaintext = match decrypt(password, envelope) {
    Some(text) => text
    None => raise vault_error("主密码错误或 vault 已损坏")
  }
  let text = @utf8.decode(plaintext) catch {
    _ => raise vault_error("vault 内容不是 UTF-8")
  }
  let json = @json.parse(text) catch {
    _ => raise vault_error("vault 内容不是合法 JSON")
  }
  { path, password, entries: json_to_entries(json), }
}

///|
pub async fn Vault::put(
  self : Vault,
  key : String,
  value : String,
) -> Unit raise VaultError {
  self.entries[key] = value
  self.persist()
}

///|
pub fn Vault::get(self : Vault, key : String) -> String? {
  self.entries.get(key)
}

///|
pub async fn Vault::delete(self : Vault, key : String) -> Unit raise VaultError {
  self.entries.remove(key)
  self.persist()
}

///|
pub fn Vault::list(self : Vault) -> Array[String] {
  let keys : Array[String] = []
  for key, _ in self.entries {
    keys.push(key)
  }
  keys
}

///|
pub fn Vault::path(self : Vault) -> String {
  self.path
}
