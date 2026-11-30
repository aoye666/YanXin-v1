///|
/// 通用假上游：按 path 返回预设响应，记录收到的请求。
///
/// 监听 127.0.0.1 随机端口；`routes` 是 path → 响应体。
async fn fake_upstream(
  routes : Map[String, String],
  requests : Array[String],
  port : @socket.TcpServer,
  stop_after : Int32,
) -> Unit {
  for _i = 0; _i < stop_after; _i = _i + 1 {
    let (conn, _addr) = port.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let request = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let body = sc.read_all() catch { _ => @utf8.encode("") }
    requests.push(request.path + " " + (body.text() catch { _ => "" }))
    let payload = match routes.get(request.path) {
      Some(text) => text
      None =>
        (
          #|{"error":"not found"}
        )
    }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    sc.send_response(200, "OK", extra_headers=headers) catch {
      _ => ()
    }
    sc.write(@utf8.encode(payload)) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
  }
}

///|
async test "embeddings：真实 HTTP 往返" {
  let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let listen = port.addr.port()
  let routes : Map[String, String] = Map([
    (
      "/v1/embeddings",
      (
        #|{"object":"list","data":[{"object":"embedding","index":0,"embedding":[0.1,0.2,0.3]}],"model":"m1","usage":{"prompt_tokens":3,"total_tokens":3}}
      ),
    ),
  ])
  let requests : Array[String] = []
  let config = @llm-gateway.parse_gateway_config(
    @json.parse(
      "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"http://127.0.0.1:" +
      listen.to_string() +
      "/v1\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
    ),
  ) catch {
    _ => fail("解析配置失败")
  }
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_upstream(routes, requests, port, 1))
    @async.sleep(80)
    let result = @llm-gateway.embeddings_with_route(
      config,
      fn(_ref) { "test-key" },
      "default",
      Json::string("hello"),
    ) catch {
      _ => fail("embeddings 调用失败")
    }
    assert_true(result.stringify().contains("0.1"))
    assert_eq(requests.length(), 1)
    assert_true(requests[0].contains("/v1/embeddings"))
    assert_true(requests[0].contains("hello"))
  })
}

///|
test "embeddings：请求体构造与解析" {
  let body = @llm-gateway.build_embeddings_body("m1", Json::string("hi"))
  assert_true(body.stringify().contains("\"model\":\"m1\""))
  assert_true(body.stringify().contains("hi"))
  let parsed = @llm-gateway.parse_embeddings_request(
    @json.parse("{\"model\":\"m1\",\"input\":[\"a\",\"b\"]}") catch {
      _ => fail("解析失败")
    },
  ) catch {
    _ => fail("提取失败")
  }
  assert_eq(parsed.0, "m1")
  assert_true(parsed.1.stringify().contains("a"))
  // 缺字段报错
  let missing = try {
    let _ = @llm-gateway.parse_embeddings_request(
      @json.parse("{\"input\":\"x\"}") catch {
        _ => Json::null()
      },
    ) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(missing, "rejected")
}

///|
test "retry：重试与模型别名判定" {
  let config = @llm-gateway.parse_gateway_config(
    @json.parse(
      "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"http://127.0.0.1:1/v1\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
    ),
  ) catch {
    _ => fail("解析配置失败")
  }
  assert_true(@llm-gateway.has_model_alias(config, "default"))
  assert_false(@llm-gateway.has_model_alias(config, "nope"))
}
