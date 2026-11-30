///|
/// 构造图片理解请求（OpenAI 兼容视觉消息）。
pub fn build_vision_request(
  image_url : String,
  model~ : String = "default",
) -> Json {
  Json::object({
    "model": Json::string(model),
    "messages": Json::array([
      Json::object({
        "role": Json::string("user"),
        "content": Json::array([
          Json::object({
            "type": Json::string("text"),
            "text": Json::string("描述这张图片"),
          }),
          Json::object({
            "type": Json::string("image_url"),
            "image_url": Json::object({ "url": Json::string(image_url) }),
          }),
        ]),
      }),
    ]),
  })
}
