///|
/// 测试用假 MCP Server（node 脚本）：按行读 JSON-RPC，回 initialize / tools/list / tools/call。
let fake_mcp_server : String =
  #|const readline = require('readline');
  #|const rl = readline.createInterface({ input: process.stdin });
  #|const send = (obj) => process.stdout.write(JSON.stringify(obj) + '\n');
  #|rl.on('line', (line) => {
  #|  let msg;
  #|  try { msg = JSON.parse(line); } catch (e) { return; }
  #|  if (!msg || msg.id === undefined) { return; }
  #|  if (msg.method === 'initialize') {
  #|    send({ jsonrpc: '2.0', id: msg.id, result: { protocolVersion: '2024-11-05', capabilities: { tools: {} }, serverInfo: { name: 'fake', version: '0.1.0' } } });
  #|  } else if (msg.method === 'tools/list') {
  #|    send({ jsonrpc: '2.0', id: msg.id, result: { tools: [ { name: 'echo', description: '回显输入', inputSchema: { type: 'object', properties: { text: { type: 'string' } } } } ] } });
  #|  } else if (msg.method === 'tools/call') {
  #|    const args = (msg.params && msg.params.arguments) || {};
  #|    send({ jsonrpc: '2.0', id: msg.id, result: { content: [ { type: 'text', text: String(args.text || '') } ] } });
  #|  } else {
  #|    send({ jsonrpc: '2.0', id: msg.id, result: {} });
  #|  }
  #|});
  #|rl.on('close', () => process.exit(0));

///|
async test "mcp：stdio 握手 / list_tools / call_tool / 注册表集成" {
  let dir = "/tmp/yanxin-mcp-\{@env.now()}"
  @fs.mkdir(dir, recursive=true, allow_exist=true) catch {
    _ => fail("创建临时目录失败")
  }
  let script = dir + "/server.js"
  @fs.write_file(script, @utf8.encode(fake_mcp_server)) catch {
    _ => fail("写假 MCP Server 失败")
  }
  let outcome = try {
    @async.with_task_group(group => {
      let client = @tool-runtime.McpClient::connect(group, "node", [script]) catch {
        _ => fail("连接 MCP Server 失败")
      }
      let init = client.initialize() catch { _ => fail("initialize 失败") }
      assert_true(init.stringify().contains("2024-11-05"))
      let tools = client.list_tools() catch { _ => fail("list_tools 失败") }
      assert_eq(tools.length(), 1)
      let result = client.call_tool(
        "echo",
        Json::object({ "text": Json::string("hello") }),
      ) catch {
        _ => fail("call_tool 失败")
      }
      assert_true(result.stringify().contains("hello"))
      let registry = @tool-runtime.ToolRegistry::new()
      let count = @tool-runtime.register_mcp_tools(registry, client, "fake") catch {
        _ => fail("register_mcp_tools 失败")
      }
      assert_eq(count, 1)
      assert_true(registry.has("mcp.fake.echo"))
      client.close()
    })
    "ok"
  } catch {
    _ => "error"
  }
  assert_eq(outcome, "ok")
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
