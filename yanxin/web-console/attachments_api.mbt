///|
/// 对话页附件上传（W10）。
///
/// 上传内容保存在 `<data_dir>/uploads/`，文件名做单段清洗，读取走
/// `resolve_workspace_path` 路径围栏；单文件上限 2MB，避免把数据目录撑爆。

///|
pub const MAX_ATTACHMENT_BYTES : Int = 2_097_152

///|
fn safe_attachment_name(name : String) -> String {
  let out = StringBuilder()
  for ch in name {
    let ok = (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') || ch == '_' || ch == '-' || ch == '.'
    if ok {
      out.write_string("\{ch}")
    } else {
      out.write_string("_")
    }
  }
  let cleaned = out.to_string().trim().to_owned()
  if cleaned == "" || cleaned == "." || cleaned == ".." {
    "attachment.txt"
  } else {
    cleaned
  }
}

///|
fn attachment_root(data_dir : String) -> String {
  data_dir + "/uploads"
}

///|
/// `POST /api/attachments`：`{name, content}`（content 可为纯文本或 base64 字段配合 `encoding:"base64"`）。
pub async fn upload_attachment(
  app : ConsoleApp,
  body : Json,
) -> ActionOutcome {
  guard app.data_dir != "" else { return ActionErr("数据目录为空，无法上传") }
  let name = safe_attachment_name(body_string(body, "name"))
  let content = body_string(body, "content")
  guard content.length() <= MAX_ATTACHMENT_BYTES else {
    return ActionErr("附件超过 2MB 上限")
  }
  let root = attachment_root(app.data_dir)
  @fs.mkdir(root, recursive=true, allow_exist=true) catch {
    _ => return ActionErr("创建上传目录失败")
  }
  let stored = @env.now().to_string() + "-" + name
  let path = root + "/" + stored
  let encoding = body_string(body, "encoding")
  let data = if encoding == "base64" {
    match decode_base64_attachment(content) {
      Some(bytes) => bytes
      None => return ActionErr("base64 附件解码失败")
    }
  } else {
    @utf8.encode(content)
  }
  @fs.write_file(
    path,
    data,
    append=false,
    create_mode=@fs.CreateMode::CreateOrTruncate,
    permission=384,
  ) catch {
    _ => return ActionErr("写入附件失败")
  }
  ActionOk(
    Json::object({
      "name": Json::string(name),
      "path": Json::string(stored),
      "size": Json::number(data.length().to_double()),
    }),
  )
}

///|
/// 简易 base64 解码（非法字符或长度不对返回 None）。
fn decode_base64_attachment(text : String) -> Bytes? {
  let clean = text.replace_all(old="\n", new="").replace_all(old="\r", new="")
    .replace_all(old=" ", new="")
  if clean.length() % 4 != 0 {
    return None
  }
  let out : Array[Byte] = []
  let mut i = 0
  while i < clean.length() {
    let a = base64_index(clean[i])
    let b = base64_index(clean[i + 1])
    guard a >= 0 && b >= 0 else { return None }
    let c_char = clean[i + 2]
    let d_char = clean[i + 3]
    let c = if c_char == '=' {
      0
    } else {
      base64_index(c_char)
    }
    let d = if d_char == '=' {
      0
    } else {
      base64_index(d_char)
    }
    guard c >= 0 && d >= 0 else { return None }
    out.push(((a << 2) | (b >> 4)).to_byte())
    if c_char != '=' {
      out.push((((b & 15) << 4) | (c >> 2)).to_byte())
    }
    if d_char != '=' {
      out.push((((c & 3) << 6) | d).to_byte())
    }
    i = i + 4
  }
  Some(Bytes::from_array(out))
}

///|
fn base64_index(code : UInt16) -> Int {
  if code >= 65 && code <= 90 {
    code.to_int() - 65
  } else if code >= 97 && code <= 122 {
    code.to_int() - 97 + 26
  } else if code >= 48 && code <= 57 {
    code.to_int() - 48 + 52
  } else if code == 43 {
    62
  } else if code == 47 {
    63
  } else {
    -1
  }
}

///|
/// `GET /api/attachments/read?path=`：读取已上传附件文本。
pub async fn read_attachment(
  app : ConsoleApp,
  path : String,
) -> ActionOutcome {
  let content = read_file(attachment_root(app.data_dir), path) catch {
    ConsoleError::ConsoleError(message~) => return ActionErr(message)
  }
  ActionOk(Json::string(content))
}

///|
/// 把对话请求携带的附件路径读成上下文（W10）；非法路径直接忽略，不中断对话。
pub async fn attachment_context(
  data_dir : String,
  paths : Array[String],
) -> String {
  if paths.length() == 0 {
    return ""
  }
  let builder = StringBuilder()
  for path in paths {
    let content = read_file(attachment_root(data_dir), path) catch {
      _ => continue
    }
    let safe = safe_attachment_name(path)
    builder.write_string("\n\n[附件：" + safe + "]\n" + content)
  }
  builder.to_string()
}
