///|
/// 密码学自检：SHA-256 / HMAC-SHA256 / PBKDF2-HMAC-SHA256 的标准测试向量。
///
/// 密码哈希的正确性不能靠「看起来对」——这里逐条对官方向量。
test "crypto：SHA-256 标准向量（FIPS 180-4）" {
  assert_eq(
    @web-console.sha256_hex_string(""),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  assert_eq(
    @web-console.sha256_hex_string("abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
  assert_eq(
    @web-console.sha256_hex_string(
      "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
    ),
    "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
  )
  // 55 字节：长度字段正好占满最后一个分组（边界）
  assert_eq(
    @web-console.sha256_hex_string(
      "1234567890123456789012345678901234567890123456789012345",
    ),
    "03c3a70e99ed5eeccd80f73771fcf1ece643d939d9ecc76f25544b0233f708e9",
  )
  // 56 字节：长度字段放不下，必须多补一个分组
  assert_eq(
    @web-console.sha256_hex_string(
      "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq1234",
    ),
    "6e869addd37c32fb6f73b343c80b777d3cfb1d21351f4438f0b5ff2bd88432ed",
  )
  // 多分组：100 万个 a（15625 个分组）
  let million = StringBuilder()
  for i = 0; i < 10_000; i = i + 1 {
    // 每行 100 个 a：10000 × 100 = 1_000_000 字节
    million.write_string("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
  }
  assert_eq(
    @web-console.sha256_hex_string(million.to_string()),
    "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0",
  )
}

///|
test "crypto：HMAC-SHA256 标准向量（RFC 4231）" {
  let key1 = Bytes::from_array(Array::make(20, b'\x0b'))
  assert_eq(
    @web-console.to_hex(
      @web-console.hmac_sha256(key1, @utf8.encode("Hi There")),
    ),
    "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7",
  )
  assert_eq(
    @web-console.to_hex(
      @web-console.hmac_sha256(
        @utf8.encode("Jefe"),
        @utf8.encode("what do ya want for nothing?"),
      ),
    ),
    "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843",
  )
  let key3 = Bytes::from_array(Array::make(20, b'\xaa'))
  assert_eq(
    @web-console.to_hex(
      @web-console.hmac_sha256(key3, Bytes::from_array(Array::make(50, b'\xdd'))),
    ),
    "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe",
  )
  // 131 字节的密钥：超过分组长度，必须先哈希成 32 字节再用
  let key6 = Bytes::from_array(Array::make(131, b'\xaa'))
  assert_eq(
    @web-console.to_hex(
      @web-console.hmac_sha256(
        key6,
        @utf8.encode("Test Using Larger Than Block-Size Key - Hash Key First"),
      ),
    ),
    "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54",
  )
}

///|
test "crypto：PBKDF2-HMAC-SHA256 标准向量" {
  let hex = fn(password : String, salt : String, iterations : Int, len : Int) {
    @web-console.to_hex(
      @web-console.pbkdf2_sha256(
        @utf8.encode(password),
        @utf8.encode(salt),
        iterations,
        len,
      ),
    )
  }
  assert_eq(
    hex("password", "salt", 1, 32),
    "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b",
  )
  assert_eq(
    hex("password", "salt", 2, 32),
    "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43",
  )
  assert_eq(
    hex("password", "salt", 4096, 32),
    "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a",
  )
  // 多分组（64 字节 = 2 个分组）+ 短密码
  assert_eq(
    hex("passwd", "salt", 1, 64),
    "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc" +
    "49ca9cccf179b645991664b39d77ef317c71b845b1e30bd509112041d3a19783",
  )
  // 非法参数：必须返回空字节，调用方按「算失败」处理
  assert_eq(
    @web-console.pbkdf2_sha256(@utf8.encode("p"), @utf8.encode("s"), 0, 32).length(),
    0,
  )
}

///|
test "crypto：常量时间比较与十六进制" {
  assert_true(@web-console.constant_time_eq("abc", "abc"))
  assert_false(@web-console.constant_time_eq("abc", "abd"))
  assert_false(@web-console.constant_time_eq("abc", "ab"))
  assert_false(@web-console.constant_time_eq("", "x"))
  assert_true(@web-console.constant_time_eq("", ""))
  assert_eq(@web-console.to_hex(Bytes::from_array([b'\x00', b'\x0f', b'\xff'])), "000fff")
}
