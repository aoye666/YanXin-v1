///|
/// 语义化版本号（`major.minor.patch`，可带 `-prerelease` 与 `+build`）。
///
/// 只在更新检查（比较发布清单里的版本与本机版本）里用到，所以这里只实现
/// semver 2.0.0 的解析与优先级比较；`+build` 元数据不参与比较，解析后丢弃。
pub struct SemVer {
  major : Int32
  minor : Int32
  patch : Int32
  /// 预发布标识（不含前导 `-`）；正式版为空串。
  pre : String
} derive(Eq, Debug)

///|
fn is_ascii_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_ascii_hex(c : Char) -> Bool {
  is_ascii_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
/// 是否全是十进制数字（空串不算）。
fn is_digits(text : String) -> Bool {
  !text.is_empty() && text.iter().all(is_ascii_digit)
}

///|
/// 预发布标识里的合法字符：`[0-9A-Za-z-]`。
fn is_pre_release_id(id : String) -> Bool {
  !id.is_empty() &&
  id.iter().all(c => is_ascii_digit(c) || (c >= 'a' && c <= 'z') ||
    (c >= 'A' && c <= 'Z') || c == '-')
}

///|
/// 解析语义化版本号。接受可选的 `v` 前缀；核心部分允许 1~3 段
/// （`1` / `1.2` 缺的段按 0 算）；任何不合法的输入返回 `None`。
pub fn parse_semver(text : String) -> SemVer? {
  let trimmed = text.trim_space().to_owned()
  let body = match trimmed.strip_prefix("v") {
    Some(rest) => rest.to_owned()
    None => trimmed
  }
  if body == "" {
    return None
  }
  // `+build` 元数据不参与比较，直接丢掉。
  let without_build = match body.split_once("+") {
    Some((head, _)) => head.to_owned()
    None => body
  }
  let (core, pre) = match without_build.split_once("-") {
    Some((head, tail)) => {
      // 有 `-` 就必须有预发布标识：`1.2.3-` 不能悄悄当成 `1.2.3`。
      let id = tail.to_owned()
      if id == "" {
        return None
      }
      (head.to_owned(), id)
    }
    None => (without_build, "")
  }
  let parts : Array[String] = []
  for part in core.split(".") {
    parts.push(part.to_owned())
  }
  if parts.length() < 1 || parts.length() > 3 {
    return None
  }
  let numbers : Array[Int32] = []
  for part in parts {
    if !is_digits(part) {
      return None
    }
    let value = @string.parse_int(part) catch { _ => return None }
    numbers.push(value)
  }
  while numbers.length() < 3 {
    numbers.push(0)
  }
  if pre != "" {
    for id in pre.split(".") {
      if !is_pre_release_id(id.to_owned()) {
        return None
      }
    }
  }
  Some(SemVer::{ major: numbers[0], minor: numbers[1], patch: numbers[2], pre })
}

///|
/// 比较两个预发布标识：空串（正式版）大于任何预发布；否则按 semver 2.0.0
/// 的规则逐段比（数字段按数值比、数字段小于字母段、字母段按字典序、
/// 前缀相同则段数多的更大）。
fn compare_pre_release(a : String, b : String) -> Int32 {
  if a == b {
    return 0
  }
  if a == "" {
    return 1
  }
  if b == "" {
    return -1
  }
  let a_ids : Array[String] = []
  for id in a.split(".") {
    a_ids.push(id.to_owned())
  }
  let b_ids : Array[String] = []
  for id in b.split(".") {
    b_ids.push(id.to_owned())
  }
  let shared = if a_ids.length() < b_ids.length() {
    a_ids.length()
  } else {
    b_ids.length()
  }
  for i in 0..<shared {
    let x = a_ids[i]
    let y = b_ids[i]
    let x_num = is_digits(x)
    let y_num = is_digits(y)
    if x_num && y_num {
      let xi = @string.parse_int(x) catch { _ => 0 }
      let yi = @string.parse_int(y) catch { _ => 0 }
      if xi != yi {
        return if xi < yi { -1 } else { 1 }
      }
    } else if x_num {
      return -1
    } else if y_num {
      return 1
    } else {
      let order = x.lexical_compare(y)
      if order != 0 {
        return if order < 0 { -1 } else { 1 }
      }
    }
  }
  if a_ids.length() == b_ids.length() {
    0
  } else if a_ids.length() < b_ids.length() {
    -1
  } else {
    1
  }
}

///|
/// 语义版本优先级比较：`<0` 表示 `a` 更旧，`>0` 表示 `a` 更新。
pub fn compare_semver(a : SemVer, b : SemVer) -> Int32 {
  if a.major != b.major {
    return if a.major < b.major { -1 } else { 1 }
  }
  if a.minor != b.minor {
    return if a.minor < b.minor { -1 } else { 1 }
  }
  if a.patch != b.patch {
    return if a.patch < b.patch { -1 } else { 1 }
  }
  compare_pre_release(a.pre, b.pre)
}

///|
pub fn SemVer::to_string(self : SemVer) -> String {
  let core = "\{self.major}.\{self.minor}.\{self.patch}"
  if self.pre == "" {
    core
  } else {
    core + "-" + self.pre
  }
}
