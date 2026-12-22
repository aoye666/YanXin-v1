///|
/// 密码学基础：纯 MoonBit 的 SHA-256 / HMAC-SHA256 / PBKDF2-HMAC-SHA256。
///
/// 为什么不复用 `foundation/audit` 的 `sha256_hex`：那份实现走 OpenSSL
/// `dlopen`（`foundation/audit/sha256.c`），库不可用时**返回空串**。
/// 密码哈希一旦退化成空串，所有账号的哈希都相等——等于把登录门拆了。
/// 密码与会话 token 这条路径必须「算不出来就失败」，所以这里自带一份
/// 实现，不依赖任何外部库；审计链仍然用它自己的 C 实现，两边互不影响。

///|
/// SHA-256 的 64 个轮常量（FIPS 180-4 §4.2.2）。
let sha256_k : Array[UInt] = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4,
  0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe,
  0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f,
  0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7,
  0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc,
  0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116,
  0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7,
  0xc67178f2,
]

///|
/// 32 位循环右移。
fn rotr(x : UInt, n : Int) -> UInt {
  (x >> n) | (x << (32 - n))
}

///|
/// SHA-256 初始状态（FIPS 180-4 §5.3.3）。
fn sha256_init_state() -> Array[UInt] {
  [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
    0x5be0cd19,
  ]
}

///|
/// 压缩一个 64 字节分组（`block[offset..offset+64]`），就地更新 `state`。
fn sha256_compress(state : Array[UInt], block : Array[Byte], offset : Int) -> Unit {
  let w : FixedArray[UInt] = FixedArray::make(64, (0 : UInt))
  for i in 0..<16 {
    let j = offset + i * 4
    w[i] = (block[j].to_int().reinterpret_as_uint() << 24) |
      (block[j + 1].to_int().reinterpret_as_uint() << 16) |
      (block[j + 2].to_int().reinterpret_as_uint() << 8) |
      block[j + 3].to_int().reinterpret_as_uint()
  }
  for i = 16; i < 64; i = i + 1 {
    let x = w[i - 15]
    let y = w[i - 2]
    let s0 = rotr(x, 7) ^ rotr(x, 18) ^ (x >> 3)
    let s1 = rotr(y, 17) ^ rotr(y, 19) ^ (y >> 10)
    w[i] = w[i - 16] + s0 + w[i - 7] + s1
  }
  let mut a = state[0]
  let mut b = state[1]
  let mut c = state[2]
  let mut d = state[3]
  let mut e = state[4]
  let mut f = state[5]
  let mut g = state[6]
  let mut h = state[7]
  for i in 0..<64 {
    let big1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
    let ch = (e & f) ^ ((e ^ 0xFFFFFFFF) & g)
    let t1 = h + big1 + ch + sha256_k[i] + w[i]
    let big0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
    let maj = (a & b) ^ (a & c) ^ (b & c)
    let t2 = big0 + maj
    h = g
    g = f
    f = e
    e = d + t1
    d = c
    c = b
    b = a
    a = t1 + t2
  }
  state[0] = state[0] + a
  state[1] = state[1] + b
  state[2] = state[2] + c
  state[3] = state[3] + d
  state[4] = state[4] + e
  state[5] = state[5] + f
  state[6] = state[6] + g
  state[7] = state[7] + h
}

///|
/// 给最后一段补齐到 64 的整数倍：`0x80` + 零 + 64 位大端比特长度。
///
/// `total_len` 是整条消息的字节数（不是这一段的），长度字段必须按它算。
fn sha256_pad(tail : Array[Byte], total_len : Int) -> Array[Byte] {
  let len = tail.length()
  let mut pad = 56 - (total_len % 64)
  if pad < 1 {
    pad = pad + 64
  }
  let out : Array[Byte] = Array::make(len + pad + 8, b'\x00')
  for i in 0..<len {
    out[i] = tail[i]
  }
  out[len] = b'\x80'
  let bits = total_len.to_int64() * 8
  for i in 0..<8 {
    out[len + pad + 7 - i] = ((bits >> (8 * i)) & 0xFF).to_int().to_byte()
  }
  out
}

///|
/// 收尾：把最后一段补齐压缩完，输出 32 字节摘要。
fn sha256_finish(
  state : Array[UInt],
  tail : Array[Byte],
  total_len : Int,
) -> Array[Byte] {
  let padded = sha256_pad(tail, total_len)
  let mut offset = 0
  while offset < padded.length() {
    sha256_compress(state, padded, offset)
    offset = offset + 64
  }
  let out : Array[Byte] = Array::make(32, b'\x00')
  for i in 0..<8 {
    let v = state[i]
    out[i * 4] = ((v >> 24) & 0xFF).reinterpret_as_int().to_byte()
    out[i * 4 + 1] = ((v >> 16) & 0xFF).reinterpret_as_int().to_byte()
    out[i * 4 + 2] = ((v >> 8) & 0xFF).reinterpret_as_int().to_byte()
    out[i * 4 + 3] = (v & 0xFF).reinterpret_as_int().to_byte()
  }
  out
}

///|
fn bytes_to_array(data : Bytes) -> Array[Byte] {
  let out : Array[Byte] = Array::make(data.length(), b'\x00')
  for i in 0..<data.length() {
    out[i] = data[i]
  }
  out
}

///|
/// SHA-256（RFC 6234）。
pub fn sha256(data : Bytes) -> Bytes {
  let state = sha256_init_state()
  let total = data.length()
  let arr = bytes_to_array(data)
  let mut offset = 0
  while offset + 64 <= total {
    sha256_compress(state, arr, offset)
    offset = offset + 64
  }
  let tail : Array[Byte] = []
  for i in offset..<total {
    tail.push(arr[i])
  }
  Bytes::from_array(sha256_finish(state, tail, total))
}

///|
/// 预处理好的 HMAC 密钥：`ipad` / `opad` 两个分组已经吸收进状态。
///
/// PBKDF2 会用同一把密钥跑几十万次 HMAC，把这两个分组提前算好，
/// 每次 HMAC 就只剩 2 次压缩（而不是 4 次）。
pub struct HmacKey {
  inner : Array[UInt]
  outer : Array[UInt]
}

///|
pub fn hmac_key(key : Bytes) -> HmacKey {
  let k = if key.length() > 64 {
    bytes_to_array(sha256(key))
  } else {
    bytes_to_array(key)
  }
  let ipad : Array[Byte] = Array::make(64, b'\x00')
  let opad : Array[Byte] = Array::make(64, b'\x00')
  for i in 0..<64 {
    let byte = if i < k.length() { k[i].to_int() } else { 0 }
    ipad[i] = (byte ^ 0x36).to_byte()
    opad[i] = (byte ^ 0x5c).to_byte()
  }
  let inner = sha256_init_state()
  sha256_compress(inner, ipad, 0)
  let outer = sha256_init_state()
  sha256_compress(outer, opad, 0)
  { inner, outer }
}

///|
/// 用预处理好的密钥算一次 HMAC-SHA256。
pub fn hmac_sha256_ctx(ctx : HmacKey, message : Array[Byte]) -> Array[Byte] {
  let inner_state = ctx.inner.copy()
  let inner_digest = sha256_finish(inner_state, message, 64 + message.length())
  let outer_state = ctx.outer.copy()
  sha256_finish(outer_state, inner_digest, 64 + 32)
}

///|
/// HMAC-SHA256（RFC 2104）。
pub fn hmac_sha256(key : Bytes, message : Bytes) -> Bytes {
  Bytes::from_array(hmac_sha256_ctx(hmac_key(key), bytes_to_array(message)))
}

///|
/// PBKDF2-HMAC-SHA256（RFC 8018 §5.2），派生 `dk_len` 字节。
///
/// 参数非法（迭代数 / 长度 <= 0）时返回空字节——调用方必须按「算失败」
/// 处理，绝不能把空串当成合法哈希。
pub fn pbkdf2_sha256(
  password : Bytes,
  salt : Bytes,
  iterations : Int,
  dk_len : Int,
) -> Bytes {
  if iterations <= 0 || dk_len <= 0 {
    return Bytes::from_array([])
  }
  let ctx = hmac_key(password)
  let salt_arr = bytes_to_array(salt)
  let out : Array[Byte] = []
  let blocks = (dk_len + 31) / 32
  for b = 1; b <= blocks; b = b + 1 {
    let msg = salt_arr.copy()
    msg.push(((b >> 24) & 0xFF).to_byte())
    msg.push(((b >> 16) & 0xFF).to_byte())
    msg.push(((b >> 8) & 0xFF).to_byte())
    msg.push((b & 0xFF).to_byte())
    let mut u = hmac_sha256_ctx(ctx, msg)
    let t = u.copy()
    for _i = 1; _i < iterations; _i = _i + 1 {
      u = hmac_sha256_ctx(ctx, u)
      for j in 0..<32 {
        t[j] = (t[j].to_int() ^ u[j].to_int()).to_byte()
      }
    }
    for j in 0..<32 {
      out.push(t[j])
    }
  }
  let result : Array[Byte] = Array::make(dk_len, b'\x00')
  for i in 0..<dk_len {
    result[i] = out[i]
  }
  Bytes::from_array(result)
}

///|
/// 小写十六进制。
pub fn to_hex(data : Bytes) -> String {
  let digits = "0123456789abcdef"
  let out = StringBuilder()
  for i in 0..<data.length() {
    let value = data[i].to_int()
    out.write_string(digits.get_char(value / 16).unwrap_or('0').to_string())
    out.write_string(digits.get_char(value % 16).unwrap_or('0').to_string())
  }
  out.to_string()
}

///|
pub fn sha256_hex(data : Bytes) -> String {
  to_hex(sha256(data))
}

///|
pub fn sha256_hex_string(text : String) -> String {
  sha256_hex(@utf8.encode(text))
}

///|
/// 常量时间比较：长度不同直接 false（长度本身不是秘密），长度相同则
/// 逐字节异或累加，不提前短路。
pub fn constant_time_eq(a : String, b : String) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut diff = 0
  for i in 0..<a.length() {
    diff = diff | (a[i].to_int() ^ b[i].to_int())
  }
  diff == 0
}
