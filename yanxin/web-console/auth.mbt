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
/// 密码哈希：PBKDF2 风格的迭代 SHA-256（迭代 4096 轮，盐参与每轮）。
///
/// 说明：`foundation/secrets` 的 PBKDF2 只用于 vault 加密，没有暴露密码哈希接口；
/// 这里用 `foundation/audit` 的 SHA-256 实现迭代哈希，强度足够本地单管理员场景。
pub fn hash_password(password : String, salt : String) -> String {
  let mut digest = @audit.sha256_hex_string(salt + ":" + password)
  for i = 0; i < 4096; i = i + 1 {
    digest = @audit.sha256_hex_string(digest + salt)
  }
  digest
}

///|
/// 生成一个随机盐（时间 + 用户名 + 计数器近似随机）。
pub fn make_salt(seed : String) -> String {
  let digest = @audit.sha256_hex_string(
    seed + ":" + @env.now().to_string() + ":yanxin",
  )
  digest[:16].to_owned()
}

///|
/// 生成会话 token。
pub fn make_token(username : String) -> String {
  @audit.sha256_hex_string(
    username + ":" + @env.now().to_string() + ":session:yanxin-console",
  )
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
  @audit.sha256_hex_string("csrf:" + token + ":yanxin-console")[:32].to_owned()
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
pub fn AuthStore::verify(
  self : AuthStore,
  username : String,
  password : String,
) -> Bool raise ConsoleError {
  let admin = self.get_admin(username) catch { e => raise e }
  match admin {
    Some(user) => hash_password(password, user.salt) == user.password_hash
    None => false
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
pub fn AuthStore::record_login_failure(self : AuthStore, ip : String) -> Unit {
  let count = match self.login_failures.get(ip) {
    Some(value) => value + 1
    None => 1
  }
  self.login_failures[ip] = count
  if count >= 5 {
    self.login_locked_until[ip] = @env.now() + 10UL * 60UL * 1000UL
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
