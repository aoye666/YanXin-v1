///|
async test "vault 初始化、写入、读取、删除与重解锁" {
  let dir = @fs.tmpdir(prefix="yanxin-vault-")
  let path = dir + "/secrets.vault"
  let vault = @secrets.Vault::init(path, "correct horse battery staple")
  @secrets.Vault::put(vault, "openai_key", "sk-test-123")
  @secrets.Vault::put(vault, "qq_secret", "qq-secret")
  assert_eq(@secrets.Vault::get(vault, "openai_key"), Some("sk-test-123"))
  @secrets.Vault::delete(vault, "qq_secret")
  assert_eq(@secrets.Vault::get(vault, "qq_secret"), None)
  let reopened = @secrets.Vault::unlock(path, "correct horse battery staple")
  assert_eq(@secrets.Vault::get(reopened, "openai_key"), Some("sk-test-123"))
  assert_eq(@secrets.Vault::list(reopened).length(), 1)
  @fs.rmdir(dir, recursive=true)
}

///|
async test "vault 错误密码失败" {
  let dir = @fs.tmpdir(prefix="yanxin-vault-bad-")
  let path = dir + "/secrets.vault"
  let vault = @secrets.Vault::init(path, "right-password")
  @secrets.Vault::put(vault, "k", "v")
  try {
    let _ = @secrets.Vault::unlock(path, "wrong-password")
    fail("expected VaultError")
  } catch {
    @secrets.VaultError::VaultError(_) => ()
    _ => fail("unexpected error")
  }
  @fs.rmdir(dir, recursive=true)
}
