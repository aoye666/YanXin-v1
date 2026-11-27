///|
test "parse_yaml 转 JSON" {
  let json = @config.parse_yaml(
    (
      #|log_level: debug
      #|server:
      #|  host: 127.0.0.1
      #|  port: 3080
      #|agents:
      #|  - xiaoyan
      #|  - test
    ),
  )
  let obj = match json {
    Object(map) => map
    _ => Map([])
  }
  assert_true(obj.get("log_level") is Some(String("debug")))
  assert_true(obj.get("server") is Some(Object(_)))
  assert_true(
    obj.get("agents") is Some(Array([String("xiaoyan"), String("test")])),
  )
}

///|
test "merge 深度合并对象" {
  let base = @config.parse_yaml(
    (
      #|server:
      #|  host: 127.0.0.1
      #|  port: 3080
      #|log_level: info
    ),
  )
  let override_value = @config.parse_yaml(
    (
      #|server:
      #|  port: 8080
    ),
  )
  let merged = @config.merge(base, override_value)
  let obj = match merged {
    Object(map) => map
    _ => Map([])
  }
  let server = match obj.get("server") {
    Some(Object(map)) => map
    _ => Map([])
  }
  assert_true(server.get("host") is Some(String("127.0.0.1")))
  assert_true(server.get("port") is Some(Number(8080.0, ..)))
  assert_true(obj.get("log_level") is Some(String("info")))
}

///|
test "schema 校验通过" {
  let json = @config.parse_yaml(
    (
      #|log_level: debug
      #|server:
      #|  port: 3080
    ),
  )
  let schema = @config.Schema::Object(
    Map([
      ("log_level", @config.Schema::String),
      ("server", @config.Schema::Object(Map([("port", @config.Schema::Int)]))),
    ]),
  )
  @config.validate(json, schema)
}

///|
test "schema 校验错误带字段路径" {
  let json = @config.parse_yaml(
    (
      #|server:
      #|  port: "not-a-number"
    ),
  )
  let schema = @config.Schema::Object(
    Map([
      ("server", @config.Schema::Object(Map([("port", @config.Schema::Int)]))),
    ]),
  )
  try {
    @config.validate(json, schema)
    fail("expected ConfigError")
  } catch {
    @config.ConfigError::ConfigError(path~, detail~) => {
      assert_eq(path, "server.port")
      assert_true(detail.contains("number"))
    }
    _ => fail("unexpected error")
  }
}

///|
async test "load_yaml_file 读取文件" {
  let dir = @fs.tmpdir(prefix="yanxin-config-")
  let path = dir + "/config.yml"
  @fs.write_file(path, @utf8.encode("log_level: warn\n"))
  let json = @config.load_yaml_file(path)
  let obj = match json {
    Object(map) => map
    _ => Map([])
  }
  assert_true(obj.get("log_level") is Some(String("warn")))
  @fs.rmdir(dir, recursive=true)
}
