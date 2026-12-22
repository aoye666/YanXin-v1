///|
/// 版本更新检查（O1）。
///
/// 只读发布清单、比较语义版本、提示新版本与下载地址；**不下载、不安装**
/// （Q102 明确不做自动静默升级）。清单来源可以是 URL，也可以是本地文件
/// （离线检查 / 测试用）。

///|
/// 默认发布清单地址：取最新 GitHub Release 里的 `release-manifest.json`，
/// 与 `build-release.sh` 默认的下载地址前缀保持一致。
let default_manifest_url : String = "https://github.com/aoye666/yanxin/releases/latest/download/release-manifest.json"

///|
/// 发布清单（`release-manifest.json`）。
///
/// 例：`{"channel":"stable","version":"0.2.0","download":"...","sha256":"..."}`
#derive(Eq, Debug)
pub struct ReleaseManifest {
  channel : String
  version : String
  download : String
  sha256 : String
}

///|
/// 解析发布清单；`version` 缺失或不是合法语义版本时返回 `None`。
/// `channel` / `download` / `sha256` 允许缺失（缺省 `stable` / 空串）。
pub fn parse_release_manifest(text : String) -> ReleaseManifest? {
  let value = @json.parse(text) catch { _ => return None }
  match value {
    Object(fields) => {
      let version = match fields.get("version") {
        Some(String(version)) => trim_ws(version)
        _ => return None
      }
      if parse_semver(version) is None {
        return None
      }
      let channel = match fields.get("channel") {
        Some(String(channel)) => {
          let trimmed = trim_ws(channel)
          if trimmed == "" {
            "stable"
          } else {
            trimmed
          }
        }
        _ => "stable"
      }
      let download = match fields.get("download") {
        Some(String(download)) => trim_ws(download)
        _ => ""
      }
      let sha256 = match fields.get("sha256") {
        Some(String(sha256)) => trim_ws(sha256)
        _ => ""
      }
      Some({ channel, version, download, sha256 })
    }
    _ => None
  }
}

///|
/// 一次更新检查的结果。
#derive(Eq, Debug)
pub struct UpdateCheck {
  current_version : String
  latest_version : String
  channel : String
  download : String
  sha256 : String
  update_available : Bool
}

///|
/// 比较本机版本与发布清单版本。当前版本不是合法语义版本时返回 `None`
/// （不拿 `unknown` 去猜新版本）。
pub fn check_update(
  current_version : String,
  manifest : ReleaseManifest,
) -> UpdateCheck? {
  let current = match parse_semver(current_version) {
    Some(value) => value
    None => return None
  }
  let latest = match parse_semver(manifest.version) {
    Some(value) => value
    None => return None
  }
  let available = compare_semver(current, latest) < 0
  Some({
    current_version,
    latest_version: manifest.version,
    channel: manifest.channel,
    download: manifest.download,
    sha256: manifest.sha256,
    update_available: available,
  })
}

///|
/// 读发布清单：`http(s)://` 走网络，其余当本地文件路径。
/// 非 2xx、读不到、非 UTF-8 都返回 `None`。
pub async fn read_manifest_source(source : String) -> String? {
  if source.has_prefix("http://") || source.has_prefix("https://") {
    let (response, body) = @http.get(source) catch { _ => return None }
    if response.code < 200 || response.code >= 300 {
      return None
    }
    let text = body.text() catch { _ => return None }
    Some(text)
  } else {
    let data = @fs.read_file(source) catch { _ => return None }
    let text = data.text() catch { _ => return None }
    Some(text)
  }
}

///|
/// 清单来源：`--manifest` 优先，其次 `YANXIN_MANIFEST_URL`，最后默认地址。
fn manifest_source_from_args(args : Array[String]) -> String {
  match arg_value(args, "--manifest") {
    Some(value) => if value == "" { default_manifest_url } else { value }
    None =>
      match @env.get_env_var("YANXIN_MANIFEST_URL") {
        Some(value) => {
          let trimmed = trim_ws(value)
          if trimmed == "" {
            default_manifest_url
          } else {
            trimmed
          }
        }
        None => default_manifest_url
      }
  }
}

///|
/// `yanxin version --check [--json] [--manifest <url|file>]`
///
/// 退出码：0 = 检查完成（无论有没有新版本），1 = 读不到 / 解析不了清单，
/// 2 = 当前版本不是合法语义版本。没有「有新版本就非零」——那样会让脚本
/// 把「可升级」当成报错。
async fn command_version_check(args : Array[String]) -> Unit {
  let source = manifest_source_from_args(args)
  let text = match read_manifest_source(source) {
    Some(text) => text
    None => {
      println("检查更新失败：读不到发布清单：\{source}")
      @env.exit(1)
    }
  }
  let manifest = match parse_release_manifest(text) {
    Some(manifest) => manifest
    None => {
      println("检查更新失败：发布清单格式不对：\{source}")
      @env.exit(1)
    }
  }
  let info = current_version_info()
  let dirs = @platform.data_dirs(data_dir_from_args(args))
  let check = match check_update(info.version, manifest) {
    Some(check) => check
    None => {
      println("检查更新失败：当前版本不是合法语义版本：\{info.version}")
      @env.exit(2)
    }
  }
  if has_flag(args, "--json") {
    println(
      Json::object({
        "version": Json::string(info.version),
        "git_sha": Json::string(info.git_sha),
        "data_dir": Json::string(dirs.root),
        "channel": Json::string(info.channel),
        "update_available": Json::boolean(check.update_available),
        "latest_version": Json::string(check.latest_version),
        "download": Json::string(check.download),
        "sha256": Json::string(check.sha256),
        "manifest_channel": Json::string(check.channel),
        "manifest": Json::string(source),
      }).stringify(),
    )
  } else if check.update_available {
    println(
      "有新版本：\{check.latest_version}（当前 \{check.current_version}，渠道 \{check.channel}）",
    )
    if check.download == "" {
      println("下载地址：发布清单未提供")
    } else {
      println("下载地址：\{check.download}")
    }
    if check.sha256 != "" {
      println("sha256：\{check.sha256}")
    }
    println("不会自动下载或安装；请手动下载后用 installer/upgrade.sh 升级。")
  } else {
    println(
      "已是最新版本：\{check.current_version}（清单版本 \{check.latest_version}）",
    )
  }
}
