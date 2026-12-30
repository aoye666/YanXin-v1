///|
/// Web 控制台错误。
pub(all) suberror ConsoleError {
  ConsoleError(message~ : String)
}

///|
pub fn console_error(message : String) -> ConsoleError {
  ConsoleError::ConsoleError(message~)
}

///|
/// PBKDF2 迭代轮数。OWASP 2023 对 PBKDF2-HMAC-SHA256 的建议值是 600 000；
/// 控制台是**单机单管理员、只监听 127.0.0.1** 的本地服务，登录一次的耗时
/// 预算按 1 秒内取，落到 120 000 轮（与 Django 4.0 的默认值同档）。
/// 调大只改这一个常量；存量哈希里记着自己的轮数，校验不受影响。
pub const PBKDF2_ITERATIONS : Int = 120_000

///|
/// 哈希格式的版本前缀：`pbkdf2-sha256$<轮数>$<64 位十六进制>`。
pub const PBKDF2_PREFIX : String = "pbkdf2-sha256"

///|
/// 密码哈希：PBKDF2-HMAC-SHA256（RFC 8018），32 字节派生密钥。
///
/// 实现见 `crypto.mbt`：自带的纯 MoonBit SHA-256，不走 OpenSSL。
/// 旧版的「4096 轮裸 SHA-256 迭代」不是 PBKDF2（没有 HMAC、盐不参与
/// 每轮），只在 `legacy_hash_password` 里留着校验存量账号。
pub fn hash_password(password : String, salt : String) -> String {
  let derived = pbkdf2_sha256(
    @utf8.encode(password),
    @utf8.encode(salt),
    PBKDF2_ITERATIONS,
    32,
  )
  PBKDF2_PREFIX +
  "$" +
  PBKDF2_ITERATIONS.to_string() +
  "$" +
  to_hex(derived)
}

///|
/// 旧版哈希（4096 轮裸 SHA-256 迭代）。
///
/// 只用于校验**升级前**写下的存量哈希：登录成功时 `AuthStore::verify`
/// 会把它原地换成 PBKDF2，之后这个函数就再也匹配不上了。
fn legacy_hash_password(password : String, salt : String) -> String {
  let mut digest = sha256_hex_string(salt + ":" + password)
  for i = 0; i < 4096; i = i + 1 {
    digest = sha256_hex_string(digest + salt)
  }
  digest
}

///|
/// 解析 `pbkdf2-sha256$<轮数>$<hex>`；不是这个格式返回 `None`。
///
/// 轮数必须是纯数字、落在 (0, 10_000_000] 内、摘要必须是 64 位十六进制，
/// 任何一项对不上都当「不是 PBKDF2 哈希」处理（回落到旧版校验）。
fn parse_pbkdf2_hash(stored : String) -> (Int, String)? {
  guard stored.find("$") is Some(first) else { return None }
  guard stored[:first] == PBKDF2_PREFIX else { return None }
  let rest = stored[first + 1:].to_owned()
  guard rest.find("$") is Some(second) else { return None }
  let iterations_text = rest[:second].to_owned()
  let digest = rest[second + 1:].to_owned()
  guard digest.length() == 64 else { return None }
  let mut iterations = 0
  for c in iterations_text {
    guard c >= '0' && c <= '9' else { return None }
    iterations = iterations * 10 + (c.to_int() - '0'.to_int())
  }
  guard iterations > 0 && iterations <= 10_000_000 else { return None }
  Some((iterations, digest))
}

///|
/// 生成一个随机盐（优先用系统随机源；不可用时退回时间 + 用户名摘要）。
pub fn make_salt(seed : String) -> String {
  match @env.rand(16) {
    Some(bytes) => to_hex(bytes)
    None => sha256_hex_string(seed + ":" + @env.now().to_string() + ":yanxin")[:16].to_owned()
  }
}

///|
/// 生成会话 token（32 字节系统随机源 → SHA-256 十六进制）。
pub fn make_token(username : String) -> String {
  match @env.rand(32) {
    Some(bytes) => sha256_hex(bytes)
    None =>
      sha256_hex_string(
        username + ":" + @env.now().to_string() + ":session:yanxin-console",
      )
  }
}

///|
/// 由会话 token 派生 CSRF token。
///
/// 为什么需要派生而不是直接复用 session token：
/// session cookie 是 `HttpOnly`，浏览器 JS 读不到它；而 CSRF 校验要求
/// 请求头里带一个与服务端记录一致的值。把 session token 派生成 CSRF 值后，
/// 服务端在渲染页面时把它写进 `<meta name="csrf-token">`，JS 读取后随
/// 写请求发送——既不暴露 session token，又能挡住跨站请求。
pub fn csrf_for_session(token : String) -> String {
  sha256_hex_string("csrf:" + token + ":yanxin-console")[:32].to_owned()
}

///|
/// 管理员账号。
pub struct AdminUser {
  username : String
  password_hash : String
  salt : String
}

///|
/// 认证存储。
pub struct AuthStore {
  db : @storage.Db
  login_failures : Map[String, Int32]
  login_locked_until : Map[String, UInt64]
}

///|
pub fn AuthStore::new(db : @storage.Db) -> AuthStore {
  { db, login_failures: Map([]), login_locked_until: Map([]), }
}

///|
/// 查询管理员；不存在返回 `None`。
pub fn AuthStore::get_admin(
  self : AuthStore,
  username : String,
) -> AdminUser? raise ConsoleError {
  let escaped = username.replace_all(old="'", new="''")
  let row = self.db.query_row(
    "SELECT username, password_hash, salt FROM admin_users WHERE username = '" +
    escaped +
    "'",
  ) catch {
    _ => raise console_error("查询管理员失败")
  }
  match row {
    Some(value) =>
      Some({
        username: value.get_text(0),
        password_hash: value.get_text(1),
        salt: value.get_text(2),
      })
    None => None
  }
}

///|
/// 创建或重置管理员账号。
pub fn AuthStore::set_admin(
  self : AuthStore,
  username : String,
  password : String,
) -> Unit raise ConsoleError {
  guard username != "" && password != "" else {
    raise console_error("用户名与密码不能为空")
  }
  let salt = make_salt(username)
  let hash = hash_password(password, salt)
  let now = @env.now()
  let escaped = username.replace_all(old="'", new="''")
  self.db.exec(
    "INSERT OR REPLACE INTO admin_users (username, password_hash, salt, created_at, updated_at) VALUES ('" +
    escaped +
    "', '" +
    hash +
    "', '" +
    salt +
    "', " +
    now.to_string() +
    ", " +
    now.to_string() +
    ")",
  ) catch {
    _ => raise console_error("保存管理员失败")
  }
}

///|
/// 校验用户名密码。
///
/// 两条路径：
/// - 存的是 PBKDF2 哈希 → 按哈希里记的轮数重算，常量时间比较；
/// - 存的是旧版裸迭代哈希 → 旧算法比对，**通过后原地升级成 PBKDF2**
///   （升级写库失败不影响本次登录，下次登录再试）。
///
/// 用户不存在时也跑一次同量级的 PBKDF2，抹平「账号是否存在」的耗时差。
pub fn AuthStore::verify(
  self : AuthStore,
  username : String,
  password : String,
) -> Bool raise ConsoleError {
  let admin = self.get_admin(username) catch { e => raise e }
  match admin {
    Some(user) =>
      match parse_pbkdf2_hash(user.password_hash) {
        Some((iterations, digest)) => {
          let derived = pbkdf2_sha256(
            @utf8.encode(password),
            @utf8.encode(user.salt),
            iterations,
            32,
          )
          constant_time_eq(to_hex(derived), digest)
        }
        None => {
          let legacy = legacy_hash_password(password, user.salt)
          if constant_time_eq(legacy, user.password_hash) {
            self.upgrade_password_hash(username, password, user.salt) catch {
              _ => ()
            }
            true
          } else {
            false
          }
        }
      }
    None => {
      let _ = pbkdf2_sha256(
        @utf8.encode(password),
        @utf8.encode("yanxin-dummy-salt"),
        PBKDF2_ITERATIONS,
        32,
      )
      false
    }
  }
}

///|
/// 把旧版哈希原地升级成 PBKDF2（保留原盐）。
fn AuthStore::upgrade_password_hash(
  self : AuthStore,
  username : String,
  password : String,
  salt : String,
) -> Unit raise ConsoleError {
  let next = hash_password(password, salt)
  self.db.exec(
    "UPDATE admin_users SET password_hash = '" +
    next +
    "', updated_at = " +
    @env.now().to_string() +
    " WHERE username = '" +
    username.replace_all(old="'", new="''") +
    "'",
  ) catch {
    _ => raise console_error("升级密码哈希失败")
  }
}

///|
/// 创建会话，返回 token。
pub fn AuthStore::create_session(
  self : AuthStore,
  username : String,
  ttl_ms~ : UInt64 = 7UL * 24UL * 60UL * 60UL * 1000UL,
) -> String raise ConsoleError {
  let token = make_token(username)
  let now = @env.now()
  self.db.exec(
    "INSERT INTO auth_sessions (token, username, expires_at, created_at) VALUES ('" +
    token +
    "', '" +
    username.replace_all(old="'", new="''") +
    "', " +
    (now + ttl_ms).to_string() +
    ", " +
    now.to_string() +
    ")",
  ) catch {
    _ => raise console_error("创建会话失败")
  }
  token
}

///|
/// 校验会话 token 是否有效。
pub fn AuthStore::verify_session(
  self : AuthStore,
  token : String,
) -> Bool raise ConsoleError {
  if token == "" {
    return false
  }
  let row = self.db.query_row(
    "SELECT expires_at FROM auth_sessions WHERE token = '" +
    token.replace_all(old="'", new="''") +
    "'",
  ) catch {
    _ => raise console_error("查询会话失败")
  }
  match row {
    Some(value) => value.get_int(0).to_uint64() > @env.now()
    None => false
  }
}

///|
/// 删除会话（登出）。
pub fn AuthStore::delete_session(
  self : AuthStore,
  token : String,
) -> Unit raise ConsoleError {
  self.db.exec(
    "DELETE FROM auth_sessions WHERE token = '" +
    token.replace_all(old="'", new="''") +
    "'",
  ) catch {
    _ => raise console_error("删除会话失败")
  }
}

///|
/// 清理过期会话。
pub fn AuthStore::cleanup_sessions(self : AuthStore) -> Unit raise ConsoleError {
  self.db.exec(
    "DELETE FROM auth_sessions WHERE expires_at <= " + @env.now().to_string(),
  ) catch {
    _ => raise console_error("清理会话失败")
  }
}

///|
/// 登录限流：同 IP 每分钟 5 次失败后锁定 10 分钟。
pub fn AuthStore::check_login_allowed(self : AuthStore, ip : String) -> Bool {
  match self.login_locked_until.get(ip) {
    Some(until) => until <= @env.now()
    None => true
  }
}

///|
/// 登录限流阈值可由安全设置覆盖（默认 5 次 / 10 分钟）。
pub fn AuthStore::record_login_failure(
  self : AuthStore,
  ip : String,
  max_failures~ : Int32 = 5,
  lock_ms~ : UInt64 = 600_000UL,
) -> Unit {
  let count = match self.login_failures.get(ip) {
    Some(value) => value + 1
    None => 1
  }
  self.login_failures[ip] = count
  if count >= max_failures {
    self.login_locked_until[ip] = @env.now() + lock_ms
    self.login_failures[ip] = 0
  }
}

///|
pub fn AuthStore::reset_login_failures(self : AuthStore, ip : String) -> Unit {
  self.login_failures.remove(ip)
  self.login_locked_until.remove(ip)
}

///|
/// 从 Cookie 头里取指定 Cookie 的值。
pub fn parse_cookie(header : String, name : String) -> String? {
  for part in header.split(";") {
    let trimmed = part.trim()
    let prefix = name + "="
    if trimmed.has_prefix(prefix) {
      return Some(trimmed[prefix.length():].to_owned())
    }
  }
  None
}

///|
/// 构造 Set-Cookie 值。
pub fn build_session_cookie(
  token : String,
  max_age_seconds~ : Int32 = 604_800,
) -> String {
  "yanxin_session=" +
  token +
  "; Path=/; HttpOnly; SameSite=Strict; Max-Age=" +
  max_age_seconds.to_string()
}

///|
/// 构造清除 Cookie 的值。
pub fn clear_session_cookie() -> String {
  "yanxin_session=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0"
}
