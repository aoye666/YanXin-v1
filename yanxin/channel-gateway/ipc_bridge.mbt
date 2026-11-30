///|
/// core ↔ gateway 的 IPC 桥。
///
/// - 事件上行：`event/message.received`（params = MessageEvent JSON）
/// - 动作下行：core 发 `action/send`，网关把 BotAction 编码成协议请求
pub struct CoreBridge {
  client : @ipc.IpcClient
  mut next_id : Int32
}

///|
pub async fn CoreBridge::connect(
  socket_path : String,
) -> CoreBridge raise ChannelError {
  let client = @ipc.IpcClient::connect(socket_path) catch {
    _ => raise channel_error("连接 core IPC 失败：\{socket_path}")
  }
  { client, next_id: 1, }
}

///|
pub fn CoreBridge::close(self : CoreBridge) -> Unit {
  self.client.close()
}

///|
pub async fn CoreBridge::send_event(
  self : CoreBridge,
  event : MessageEvent,
) -> Unit raise ChannelError {
  let id = self.next_id
  self.next_id = self.next_id + 1
  let _ = self.client.request(id, "event/message.received", event.to_json()) catch {
    _ => raise channel_error("上报消息事件失败")
  }
}

///|
/// 把 `action/send` 的 JSON 编码成具体协议的请求体。
///
/// 返回 `{protocol, request}`；`request` 结构由各协议适配器定义
/// （Milky/OneBot 是 `{action, params}`，QQ 官方是 `{method, path, body}`）。
pub fn encode_action_for(
  protocol : String,
  action_json : Json,
) -> Json raise ChannelError {
  let action = BotAction::from_json(action_json) catch {
    _ => raise channel_error("动作 JSON 非法")
  }
  let request = match protocol {
    "milky" => milky_encode_action(action) catch { e => raise e }
    "onebot11" => onebot11_encode_action(action) catch { e => raise e }
    "qq-official" => qqofficial_encode_action(action) catch { e => raise e }
    _ => raise channel_error("未知渠道协议：\{protocol}")
  }
  Json::object({ "protocol": Json::string(protocol), "request": request })
}
