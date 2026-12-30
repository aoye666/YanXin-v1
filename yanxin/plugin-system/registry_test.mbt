///|
async fn temp_db(name : String) -> @storage.Db {
  let path = "/tmp/yanxin-plugin-\{name}-\{@env.now().to_string()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, @plugin-system.plugin_system_migrations()) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
async test "扫描：合法插件 + 坏 manifest 不中断" {
  let base = "/tmp/yanxin-plugins-scan-\{@env.now().to_string()}"
  @fs.mkdir(base, recursive=true, allow_exist=true) catch {
    _ => fail("创建目录失败")
  }
  // 好插件 1
  let good1 = base + "/good1"
  @fs.mkdir(good1, recursive=true, allow_exist=true) catch {
    _ => fail("创建目录失败")
  }
  @fs.write_file(
    good1 + "/manifest.json",
    @utf8.encode(
      (
        #|{"id":"yanxin.good1","version":"0.1.0","apiVersion":"1","type":"native","entry":{"linux-x64":"bin/x"},"permissions":["memory.read"],"capabilities":["tool"]}
      ),
    ),
  ) catch {
    _ => fail("写 manifest 失败")
  }
  // 好插件 2
  let good2 = base + "/good2"
  @fs.mkdir(good2, recursive=true, allow_exist=true) catch {
    _ => fail("创建目录失败")
  }
  @fs.write_file(
    good2 + "/manifest.json",
    @utf8.encode(
      (
        #|{"id":"yanxin.good2","version":"0.2.0","apiVersion":"1","type":"native","entry":{"linux-x64":"bin/y"}}
      ),
    ),
  ) catch {
    _ => fail("写 manifest 失败")
  }
  // 坏插件
  let bad = base + "/bad"
  @fs.mkdir(bad, recursive=true, allow_exist=true) catch {
    _ => fail("创建目录失败")
  }
  @fs.write_file(bad + "/manifest.json", @utf8.encode("not json")) catch {
    _ => fail("写 manifest 失败")
  }
  let result = @plugin-system.scan_plugins(base) catch {
    _ => fail("扫描失败")
  }
  assert_eq(result.manifests().length(), 2)
  assert_eq(result.errors().length(), 1)
  // 注册到库
  let db = temp_db("register")
  for manifest in result.manifests() {
    @plugin-system.register_plugin(db, manifest) catch {
      _ => fail("注册失败")
    }
  }
  let plugins = @plugin-system.list_plugins(db) catch { _ => [] }
  assert_eq(plugins.length(), 2)
  assert_eq(plugins[0].status().to_string(), "inactive")
  // 状态更新
  @plugin-system.set_plugin_status(
    db,
    plugins[0].manifest().id(),
    @plugin-system.Active,
  ) catch {
    _ => fail("更新状态失败")
  }
  let after = @plugin-system.list_plugins(db) catch { _ => [] }
  assert_eq(after[0].status().to_string(), "active")
  db.close()
  @fs.rmdir(base, recursive=true) catch {
    _ => ()
  }
}

///|
async test "扫描：目录不存在返回空" {
  let result = @plugin-system.scan_plugins(
    "/tmp/definitely-not-exist-\{@env.now().to_string()}",
  ) catch {
    _ => fail("扫描失败")
  }
  assert_eq(result.manifests().length(), 0)
  assert_eq(result.errors().length(), 0)
}

///|
/// P6：configSchema 随插件注册落库，list_plugins 能直接给控制台表单消费。
async test "P6：configSchema 落库并读回" {
  let db = temp_db("schema")
  let schema = "{\"type\":\"object\",\"properties\":{\"token\":{\"type\":\"string\",\"title\":\"令牌\"}},\"required\":[\"token\"]}"
  let manifest = @plugin-system.parse_manifest(
    "{\"id\":\"yanxin.schema\",\"version\":\"0.1.0\",\"apiVersion\":\"1\",\"type\":\"native\"," +
    "\"entry\":{\"linux-x64\":\"entry.sh\"},\"configSchema\":" +
    schema +
    "}",
    "/tmp/yanxin-schema",
  ) catch {
    _ => fail("解析 manifest 失败")
  }
  @plugin-system.register_plugin(db, manifest) catch {
    _ => fail("注册失败")
  }
  let rows = @plugin-system.list_plugins(db) catch { _ => [] }
  assert_eq(rows.length(), 1)
  assert_eq(rows[0].manifest().config_schema(), schema)
  let fields = @plugin-system.config_schema_fields(rows[0].manifest()) catch {
    _ => fail("表单字段展开失败")
  }
  assert_eq(fields.length(), 1)
  assert_eq(fields[0].key(), "token")
  assert_true(fields[0].required())
  db.close()
}
