///|
test "parse_model_ids：标准 data 数组 / 裸数组 / 空" {
  let standard = @json.parse(
    "{\"data\":[{\"id\":\"gpt-4o\"},{\"id\":\"gpt-4o-mini\"}]}",
  ) catch {
    _ => fail("解析失败")
  }
  let ids = @llm-gateway.parse_model_ids(standard)
  assert_eq(ids.length(), 2)
  assert_eq(ids[0], "gpt-4o")
  let bare = @json.parse("[{\"id\":\"m1\"},{\"id\":\"m2\"}]") catch {
    _ => fail("解析失败")
  }
  assert_eq(@llm-gateway.parse_model_ids(bare).length(), 2)
  let empty = @json.parse("{\"data\":[]}") catch { _ => fail("解析失败") }
  assert_eq(@llm-gateway.parse_model_ids(empty).length(), 0)
  let junk = @json.parse("{\"foo\":1}") catch { _ => fail("解析失败") }
  assert_eq(@llm-gateway.parse_model_ids(junk).length(), 0)
}

///|
/// 假 /models 上游：记录收到的路径与鉴权头，回声到响应里便于断言。
async fn fake_models_upstream(
  server : @socket.TcpServer,
  captured : Map[String, String],
) -> Unit {
  let (conn, _addr) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let request = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  captured["path"] = request.path
  captured["auth"] = match
    request.headers.get(@http.CaseInsensitiveString("authorization")) {
    Some(value) => value
    None => ""
  }
  captured["x_api_key"] = match
    request.headers.get(@http.CaseInsensitiveString("x-api-key")) {
    Some(value) => value
    None => ""
  }
  captured["anthropic_version"] = match
    request.headers.get(@http.CaseInsensitiveString("anthropic-version")) {
    Some(value) => value
    None => ""
  }
  let _body = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => ()
  }
  sc.write(
    @utf8.encode("{\"data\":[{\"id\":\"model-a\"},{\"id\":\"model-b\"}]}"),
  ) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
async test "list_models：openai 协议走 GET /models + Bearer 头" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_models_upstream(server, captured))
    @async.sleep(60)
    let models = @llm-gateway.list_models(
      "http://127.0.0.1:\{port}/v1",
      "sk-test",
    ) catch {
      _ => fail("list_models 失败")
    }
    assert_eq(models.length(), 2)
    assert_eq(models[0], "model-a")
  })
  assert_eq(captured.get("path"), Some("/v1/models"))
  assert_eq(captured.get("auth"), Some("Bearer sk-test"))
}

///|
async test "list_models：anthropic 协议走 x-api-key + anthropic-version" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_models_upstream(server, captured))
    @async.sleep(60)
    let models = @llm-gateway.list_models(
      "http://127.0.0.1:\{port}",
      "sk-ant",
      protocol="anthropic",
    ) catch {
      _ => fail("list_models 失败")
    }
    assert_eq(models.length(), 2)
  })
  assert_eq(captured.get("path"), Some("/models"))
  assert_eq(captured.get("x_api_key"), Some("sk-ant"))
  assert_eq(captured.get("anthropic_version"), Some("2023-06-01"))
  assert_eq(captured.get("auth"), Some(""))
}

///|
async test "list_models：上游 401 映射为 Auth 错误" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      let (conn, _) = server.accept() catch { _ => return }
      let sc = @http.ServerConnection::new(conn)
      let _ = sc.read_request() catch { _ => return }
      let _ = sc.read_all() catch { _ => @utf8.encode("") }
      sc.send_response(401, "Unauthorized") catch {
        _ => ()
      }
      sc.write(@utf8.encode("{\"error\":\"bad key\"}")) catch {
        _ => ()
      }
      sc.end_response() catch {
        _ => ()
      }
      sc.close()
    })
    @async.sleep(60)
    let outcome = try {
      let _ = @llm-gateway.list_models("http://127.0.0.1:\{port}", "bad") catch {
        e => raise e
      }
      "ok"
    } catch {
      @llm-gateway.LlmError::Auth(_) => "auth"
      _ => "other"
    }
    assert_eq(outcome, "auth")
  })
}
