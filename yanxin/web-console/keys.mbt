///|
/// API Key 的加密保存与解析。
///
/// 用户在控制台直接粘贴 API Key，这里负责：
/// 1. **加密落盘**：写进 `<data-dir>/secrets.vault`（AES-256-GCM 信封，
///    复用 `foundation/secrets` 的 Vault）；`config.yml` 里只留 `key_ref` 引用名。
/// 2. **自动主密钥**：Vault 需要主密码，但普通用户不会管理主密码。
///    首次使用时自动生成一个随机主密钥，存 `<data-dir>/vault.key`（0600）。
///    这层加密防的是「vault 文件单独泄露」（备份、误传、截图目录列表），
///    **不防**拿到整个数据目录的人——key 和 vault 在同一目录，这是
///    单用户本地控制台的取舍，如实写在这里。
/// 3. **解析优先级**：`YANXIN_KEY_<REF>` 环境变量 > vault > `YANXIN_KEY` 全局。
///    环境变量优先是为了让 systemd/Docker 注入能覆盖本地存储。

///|
/// 主密钥文件路径。
fn vault_key_path(data_dir : String) -> String {
  data_dir + "/vault.key"
}

///|
/// vault 文件路径。
pub fn vault_path(data_dir : String) -> String {
  data_dir + "/secrets.vault"
}

///|
/// 读主密钥；不存在则生成一个并落盘（0600）。
///
/// 生成方式与 `make_salt` 同源（SHA-256(时间+盐)），对本地单用户场景足够；
/// 它不是给用户记的密码，只是加密信封的密钥材料。
async fn vault_master_key(data_dir : String) -> String? {
  let path = vault_key_path(data_dir)
  let exists = @fs.exists(path) catch { _ => false }
  if exists {
    let raw = @fs.read_file(path) catch { _ => return None }
    let text = raw.text() catch { _ => return None }
    let trimmed = text.trim()
    if trimmed == "" {
      return None
    }
    return Some(trimmed.to_owned())
  }
  let entropy = match @env.rand(32) {
    Some(bytes) => @audit.sha256_hex(bytes)
    None => ""
  }
  let material = @audit.sha256_hex_string(
    "vault-master:" + @env.now().to_string() + ":" + data_dir + ":" + entropy,
  )
  let written = try {
    @fs.write_file(
      path,
      @utf8.encode(material),
      append=false,
      create_mode=@fs.CreateMode::CreateNew,
      permission=384,
    )
    true
  } catch {
    _ => false
  }
  if !written {
    return None
  }
  Some(material)
}

///|
/// 打开（或首次创建）数据目录的 vault。
pub async fn open_vault(data_dir : String) -> @secrets.Vault? {
  let master = vault_master_key(data_dir) catch { _ => None }
  let password = match master {
    Some(value) => value
    None => return None
  }
  let path = vault_path(data_dir)
  let exists = @fs.exists(path) catch { _ => false }
  if exists {
    Some(@secrets.Vault::unlock(path, password)) catch {
      _ => None
    }
  } else {
    Some(@secrets.Vault::init(path, password)) catch {
      _ => None
    }
  }
}

///|
/// 把 API Key 加密存进 vault。返回是否成功。
pub async fn store_api_key(
  data_dir : String,
  key_ref : String,
  secret : String,
) -> Bool {
  guard key_ref != "" && secret != "" else { return false }
  let vault = open_vault(data_dir) catch { _ => None }
  match vault {
    Some(value) => {
      let stored = try {
        value.put(key_ref, secret)
        true
      } catch {
        _ => false
      }
      stored
    }
    None => false
  }
}

///|
/// 删除 vault 里的一个 key（provider 删除时联动）。
pub async fn delete_api_key(data_dir : String, key_ref : String) -> Unit {
  let vault = open_vault(data_dir) catch { _ => None }
  match vault {
    Some(value) => value.delete(key_ref) catch { _ => () }
    None => ()
  }
}

///|
/// key_ref → 环境变量名（大写、非字母数字转 `_`）。
pub fn key_env_name(reference : String) -> String {
  let upper = reference.to_upper()
  let mut name = "YANXIN_KEY_"
  for ch in upper {
    let is_alnum = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9')
    if is_alnum {
      name = name + ch.to_string()
    } else {
      name = name + "_"
    }
  }
  name
}

///|
/// 解析真实 key：`YANXIN_KEY_<REF>` > vault > `YANXIN_KEY`。都没有返回空串。
pub async fn lookup_api_key(data_dir : String, reference : String) -> String {
  if reference == "" {
    return ""
  }
  match @env.get_env_var(key_env_name(reference)) {
    Some(value) if value != "" => return value
    _ => ()
  }
  let vault = open_vault(data_dir) catch { _ => None }
  match vault {
    Some(value) =>
      match value.get(reference) {
        Some(secret) if secret != "" => return secret
        _ => ()
      }
    None => ()
  }
  match @env.get_env_var("YANXIN_KEY") {
    Some(value) => value
    None => ""
  }
}

///|
/// 某个 key_ref 是否已经有可用 key（env 或 vault），供 UI 显示「已配置」。
/// 注意：**不返回 key 本身**，页面永远不回显密钥。
pub async fn has_api_key(data_dir : String, reference : String) -> Bool {
  let value = lookup_api_key(data_dir, reference) catch { _ => "" }
  value != ""
}
