///|
/// 探测当前环境是否允许 `posix_openpt`。
///
/// 背景：本仓库的开发容器（Landlock / seccomp 沙箱）会拒绝对 `/dev/ptmx`
/// 的 open，返回 `EACCES`。生产部署是宿主机 systemd 直跑，不受此限。
/// 因此测试遇到 `EACCES` 时明确跳过并给出原因，而不是判失败；
/// 真实 PTY 验证在宿主机上做（见 `docs/HANDOFF-foundation.md`）。
fn pty_unavailable(message : String) -> Bool {
  let denied = message.contains("errno=13") ||
    message.contains("Permission denied")
  if denied {
    println(
      "[SKIP] 当前沙箱环境禁止 openpt（EACCES）；PTY 需在宿主机或 CI 上验证",
    )
  }
  denied
}

///|
/// PTY 最小验证：起一个一次性命令，读回输出，等退出码。
async test "PTY 起一个 shell 命令并读回输出" {
  let session = @process.PtySession::spawn("echo hello-pty") catch {
    @process.PtyError::PtyError(message~) =>
      if pty_unavailable(message) {
        return
      } else {
        fail("PTY spawn 失败：\{message}")
      }
    _ => fail("PTY spawn 失败（未知错误）")
  }
  let buf = StringBuilder()
  // read_some 是非阻塞轮询：无数据返回 None，不能据此 break，
  // 需要带休眠重试直到读到目标输出或超时。
  for i = 0; i < 100; i = i + 1 {
    let chunk = session.read_some() catch { _ => None }
    match chunk {
      Some(data) => buf.write_string(@utf8.decode(data) catch { _ => "" })
      None => ()
    }
    if buf.to_string().contains("hello-pty") {
      break
    }
    @async.sleep(20)
  }
  let out = buf.to_string()
  // PTY 会把 `\n` 转成 `\r\n`，所以只断言内容。
  assert_true(out.contains("hello-pty"))
  let code = session.wait()
  assert_eq(code, 0)
  session.close()
}

///|
/// PTY 的窗口尺寸与信号语义：起一个长命令、resize、SIGTERM 终止。
async test "PTY 可 resize 并可被信号终止" {
  let session = @process.PtySession::spawn("sleep 30") catch {
    @process.PtyError::PtyError(message~) =>
      if pty_unavailable(message) {
        return
      } else {
        fail("PTY spawn 失败：\{message}")
      }
    _ => fail("PTY spawn 失败（未知错误）")
  }
  session.resize(rows=40, cols=120) catch {
    _ => fail("resize 失败")
  }
  session.kill(signal=15)
  let code = session.wait()
  // 被 SIGTERM 杀死：128 + 15
  assert_eq(code, 143)
  session.close()
}

///|
/// 子进程 pid 必须是正数，否则审计和 kill 都会失效。
async test "PTY 会话暴露有效 pid" {
  let session = @process.PtySession::spawn("true") catch {
    @process.PtyError::PtyError(message~) =>
      if pty_unavailable(message) {
        return
      } else {
        fail("PTY spawn 失败：\{message}")
      }
    _ => fail("PTY spawn 失败（未知错误）")
  }
  assert_true(session.pid() > 0)
  let _ = session.wait()
  session.close()
}
