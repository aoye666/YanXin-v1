///|
/// 加密错误。
pub(all) suberror VaultError {
  VaultError(message~ : String)
}

///|
pub fn vault_error(message : String) -> VaultError {
  VaultError::VaultError(message~)
}

///|
#borrow(password, plaintext)
extern "C" fn crypto_encrypt(
  password : Bytes,
  password_len : Int32,
  plaintext : Bytes,
  plaintext_len : Int32,
) -> Bytes = "moonbit_crypto_encrypt"

///|
#borrow(password, data)
extern "C" fn crypto_decrypt(
  password : Bytes,
  password_len : Int32,
  data : Bytes,
  data_len : Int32,
) -> Bytes = "moonbit_crypto_decrypt"

///|
/// 用 OpenSSL AES-256-GCM 加密；返回自包含信封（salt/iv/tag/ciphertext）。
pub fn encrypt(password : String, plaintext : String) -> Bytes raise VaultError {
  let pwd = @utf8.encode(password)
  let data = @utf8.encode(plaintext)
  let out = crypto_encrypt(pwd, pwd.length(), data, data.length())
  if out.length() == 0 {
    raise vault_error("加密失败")
  }
  out
}

///|
/// 解密信封；错误密码或损坏返回空字节。
pub fn decrypt(password : String, envelope : Bytes) -> Bytes? {
  let pwd = @utf8.encode(password)
  let out = crypto_decrypt(pwd, pwd.length(), envelope, envelope.length())
  if out.length() == 0 {
    None
  } else {
    Some(out)
  }
}

///|
/// 系统钥匙串适配：首版 Linux 没有可移植实现，统一回退到加密保险库。
pub fn keyring_available() -> Bool {
  false
}

///|
/// 尝试从系统钥匙串读取主密码；不可用返回 None。
pub fn keyring_get(service : String) -> String? {
  let _ = service
  None
}
