///|
test "qqofficial_ws：identify / heartbeat 载荷" {
  let payload = @channel-gateway.qqofficial_identify_payload(
    "QQBot abc",
    @channel-gateway.QQ_OFFICIAL_INTENTS,
  )
  assert_true(payload.contains("\"op\":2"))
  assert_true(payload.contains("QQBot abc"))
  assert_true(payload.contains("33554432"))
  let hb = @channel-gateway.qqofficial_heartbeat_payload(Some(7))
  assert_true(hb.contains("\"op\":1"))
  assert_true(hb.contains("\"d\":7"))
  let first = @channel-gateway.qqofficial_heartbeat_payload(None)
  assert_true(first.contains("null"))
}

///|
test "qqofficial_ws：hello / op / seq / dispatch 解析" {
  let hello = "{\"op\":10,\"d\":{\"heartbeat_interval\":41250}}"
  assert_eq(@channel-gateway.qqofficial_parse_hello(hello), Some(41250))
  assert_eq(@channel-gateway.qqofficial_frame_op(hello), 10)
  let dispatch = "{\"op\":0,\"s\":42,\"t\":\"C2C_MESSAGE_CREATE\",\"d\":{\"id\":\"m1\"}}"
  assert_eq(@channel-gateway.qqofficial_frame_op(dispatch), 0)
  assert_eq(@channel-gateway.qqofficial_frame_seq(dispatch), Some(42))
  assert_eq(
    @channel-gateway.qqofficial_dispatch_kind(dispatch),
    "C2C_MESSAGE_CREATE",
  )
  let ready = "{\"op\":0,\"s\":1,\"t\":\"READY\",\"d\":{\"session_id\":\"sess-1\"}}"
  assert_eq(@channel-gateway.qqofficial_ready_session(ready), "sess-1")
  assert_eq(@channel-gateway.qqofficial_frame_op("not json"), -1)
}

///|
test "qqofficial_ws：回复体带 msg_id / msg_seq" {
  let body = @channel-gateway.qqofficial_reply_body("收到", "m1", 1)
  assert_true(body.contains("\"content\":\"收到\""))
  assert_true(body.contains("\"msg_id\":\"m1\""))
  assert_true(body.contains("\"msg_seq\":1"))
  assert_true(body.contains("\"msg_type\":0"))
}
