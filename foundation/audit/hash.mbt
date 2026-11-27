///|
#borrow(data)
extern "C" fn sha256_bytes(data : Bytes, len : Int32) -> Bytes = "moonbit_sha256"

///|
const HEX_DIGITS : String = "0123456789abcdef"

///|
/// 计算 SHA-256 并返回小写十六进制；OpenSSL 不可用时返回空串。
pub fn sha256_hex(data : Bytes) -> String {
  let digest = sha256_bytes(data, data.length())
  if digest.length() == 0 {
    return ""
  }
  let out = StringBuilder()
  for i in 0..<digest.length() {
    let value = digest[i].to_int()
    let high = value / 16
    let low = value % 16
    out.write_string(HEX_DIGITS.get_char(high).unwrap_or('0').to_string())
    out.write_string(HEX_DIGITS.get_char(low).unwrap_or('0').to_string())
  }
  out.to_string()
}

///|
pub fn sha256_hex_string(text : String) -> String {
  sha256_hex(@utf8.encode(text))
}
