///|
/// HTTP 处理结果。
pub struct HttpResult {
  status : Int32
  body : String
  content_type : String
  set_cookie : String?
  location : String?
}

///|
pub fn HttpResult::new(
  status : Int32,
  body : String,
  content_type~ : String = "application/json; charset=utf-8",
  set_cookie~ : String? = None,
  location~ : String? = None,
) -> HttpResult {
  { status, body, content_type, set_cookie, location, }
}

///|
/// 控制台前端脚本（无外链、无 innerHTML；只用 textContent / createElement）。
pub fn app_js() -> String {
  "const $ = (id) => document.getElementById(id);\n" +
  "function csrfToken() {\n" +
  "  const meta = document.querySelector('meta[name=\"csrf-token\"]');\n" +
  "  return meta ? meta.getAttribute('content') : '';\n" +
  "}\n" +
  "async function api(path, options) {\n" +
  "  const opts = options || {};\n" +
  "  const method = (opts.method || 'GET').toUpperCase();\n" +
  "  const headers = Object.assign({'Content-Type':'application/json'}, opts.headers || {});\n" +
  "  if (method !== 'GET') { headers['X-CSRF-Token'] = csrfToken(); }\n" +
  "  const response = await fetch(path, Object.assign({credentials:'same-origin'}, opts, {headers}));\n" +
  "  let data = null;\n" +
  "  try { data = await response.json(); } catch (e) { data = { ok:false, error:'invalid_json' }; }\n" +
  "  return { status: response.status, data };\n" +
  "}\n" +
  "const TITLES = { dialogue:'对话', tasks:'任务', terminal:'终端', files:'文件', memory:'记忆',\n" +
  "  scheduler:'定时', overview:'总览', agents:'Agent 与人格', connection:'连接与模型',\n" +
  "  capability:'能力', system:'系统' };\n" +
  "const API = { dialogue:'sessions', tasks:'tasks', memory:'memories', scheduler:'jobs',\n" +
  "  overview:'overview', agents:'agents', connection:'providers', capability:'plugins', system:'system' };\n" +
  app_js_nav_meta() +
  "function el(tag, cls, text) {\n" +
  "  const node = document.createElement(tag);\n" +
  "  if (cls) node.className = cls;\n" +
  "  if (text !== undefined) node.textContent = text;\n" +
  "  return node;\n" +
  "}\n" +
  "function clear(node) { while (node.firstChild) node.removeChild(node.firstChild); }\n" +
  "function renderStats(data) {\n" +
  "  const grid = el('div', 'grid');\n" +
  "  const labels = { accounts:'渠道账号', jobs:'定时任务', memories:'记忆条目', agents:'Agent', tasks:'任务' };\n" +
  "  Object.keys(labels).forEach((key) => {\n" +
  "    const card = el('div', 'card stat');\n" +
  "    card.appendChild(el('div', 'k', labels[key]));\n" +
  "    card.appendChild(el('div', 'v', String(data[key] === undefined ? 0 : data[key])));\n" +
  "    grid.appendChild(card);\n" +
  "  });\n" +
  "  return grid;\n" +
  "}\n" +
  "function renderTable(rows) {\n" +
  "  if (!Array.isArray(rows) || rows.length === 0) return el('div', 'empty', '暂无数据');\n" +
  "  const keys = Object.keys(rows[0]);\n" +
  "  const fmt = (v) => typeof v === 'object' ? JSON.stringify(v) : String(v);\n" +
  "  const wrap = el('div');\n" +
  "  const table = el('table', 'tbl');\n" +
  "  const head = el('tr');\n" +
  "  keys.forEach((k) => head.appendChild(el('th', null, k)));\n" +
  "  const thead = el('thead'); thead.appendChild(head); table.appendChild(thead);\n" +
  "  const tbody = el('tbody');\n" +
  "  rows.forEach((row) => {\n" +
  "    const tr = el('tr');\n" +
  "    keys.forEach((k) => tr.appendChild(el('td', 'mono', fmt(row[k]))));\n" +
  "    tbody.appendChild(tr);\n" +
  "  });\n" +
  "  table.appendChild(tbody);\n" +
  "  wrap.appendChild(table);\n" +
  "  const cards = el('div', 'cards');\n" +
  "  rows.forEach((row) => {\n" +
  "    const c = el('div', 'card row-card');\n" +
  "    keys.forEach((k) => {\n" +
  "      const kv = el('div', 'kv');\n" +
  "      kv.appendChild(el('span', 'k', k));\n" +
  "      kv.appendChild(el('span', 'v mono', fmt(row[k])));\n" +
  "      c.appendChild(kv);\n" +
  "    });\n" +
  "    cards.appendChild(c);\n" +
  "  });\n" +
  "  wrap.appendChild(cards);\n" +
  "  return wrap;\n" +
  "}\n" +
  "async function show(page) {\n" +
  "  const content = $('content');\n" +
  "  if (!content) return;\n" +
  "  if (window.__termCleanup) { window.__termCleanup(); window.__termCleanup = null; }\n" +
  "  document.querySelectorAll('.nav li').forEach((item) => item.classList.toggle('active', item.dataset.page === page));\n" +
  "  const title = $('page-title');\n" +
  "  if (title) title.textContent = TITLES[page] || page;\n" +
  "  clear(content);\n" +
  "  if (page === 'terminal') { content.appendChild(renderTerminal()); return; }\n" +
  "  if (page === 'dialogue') { content.appendChild(renderDialogue()); return; }\n" +
  "  if (page === 'files') { content.appendChild(renderFiles()); return; }\n" +
  "  if (page === 'memory') { content.appendChild(renderMemories()); return; }\n" +
  "  if (page === 'tasks') { content.appendChild(renderTasks()); return; }\n" +
  "  if (page === 'system') { content.appendChild(renderSystem()); return; }\n" +
  "  if (page === 'plugin-pages') { content.appendChild(renderPluginPages()); return; }\n" +
  "  if (page.indexOf('plugin:') === 0) { content.appendChild(renderPluginPage(page.slice(7))); return; }\n" +
  "  content.appendChild(el('div', 'empty', '加载中…'));\n" +
  "  const resource = API[page] || page;\n" +
  "  const result = await api('/api/' + resource);\n" +
  "  clear(content);\n" +
  "  if (result.status === 401) { location.href = '/'; return; }\n" +
  "  if (!result.data || !result.data.ok) {\n" +
  "    content.appendChild(el('div', 'card err', '请求失败：' + ((result.data && result.data.error) || result.status)));\n" +
  "    return;\n" +
  "  }\n" +
  "  const data = result.data.data;\n" +
  "  const card = el('div', 'card');\n" +
  "  if (page === 'overview' && data && typeof data === 'object' && !Array.isArray(data)) {\n" +
  "    card.appendChild(renderStats(data));\n" +
  "  } else if (page === 'system' && data && typeof data === 'object' && !Array.isArray(data)) {\n" +
  "    Object.keys(data).forEach((k) => {\n" +
  "      const line = el('div', 'mono');\n" +
  "      line.textContent = k + ': ' + (typeof data[k] === 'object' ? JSON.stringify(data[k]) : data[k]);\n" +
  "      card.appendChild(line);\n" +
  "    });\n" +
  "  } else if (Array.isArray(data)) {\n" +
  "    card.appendChild(renderTable(data));\n" +
  "  } else {\n" +
  "    card.appendChild(el('div', 'empty', '该页面暂无数据'));\n" +
  "  }\n" +
  "  content.appendChild(card);\n" +
  "  const createCard = renderCreate(page);\n" +
  "  if (createCard) content.insertBefore(createCard, content.firstChild);\n" +
  "  if (page === 'agents' && Array.isArray(data)) content.appendChild(renderAgents(data));\n" +
  "  if (page === 'connection') { if (Array.isArray(data)) { clear(card); card.appendChild(renderProviders(data)); } content.appendChild(renderMcpPanel()); content.appendChild(renderA2aPanel()); }\n" +
  "}\n" +
  // ---- 各页面的写入表单 ----
  "const PROTOCOL_OPTIONS = [['openai','OpenAI 兼容（Chat Completions）'],['openai-responses','OpenAI Responses（新协议）'],['anthropic','Anthropic Messages'],['google','Google Gemini']];\n" +
  "const BASE_URL_HINTS = { openai:'例 https://api.openai.com/v1', 'openai-responses':'例 https://api.openai.com/v1', anthropic:'例 https://api.anthropic.com/v1', google:'例 https://generativelanguage.googleapis.com/v1beta' };\n" +
  "const CREATES = {\n" +
  "  connection: {title:'添加上游', endpoint:'/api/providers', fields:[\n" +
  "    {k:'name', label:'名称', value:'default'},\n" +
  "    {k:'protocol', label:'协议', type:'select', value:'openai', options:PROTOCOL_OPTIONS},\n" +
  "    {k:'base_url', label:'服务地址 base_url'},\n" +
  "    {k:'api_key', label:'API Key（粘贴后加密保存，不回显）', type:'password'},\n" +
  "    {k:'models', label:'模型（点「发现模型」勾选，或手动逗号分隔）'}]},\n" +
  "  agents: {title:'新建 Agent / 人格', endpoint:'/api/agents', fields:[\n" +
  "    {k:'id', label:'Agent ID（单段名，如 yanzhi2）'}, {k:'name', label:'显示名称'}]},\n" +
  "  scheduler: {title:'新增定时任务', endpoint:'/api/jobs', fields:[\n" +
  "    {k:'name', label:'任务名'}, {k:'kind', label:'类型 cron / interval / once', value:'cron'},\n" +
  "    {k:'spec', label:'表达式（如 0 9 * * * 或 30m）'}, {k:'payload', label:'载荷（可空）'}]},\n" +
  "  tasks: {title:'新建任务', endpoint:'/api/tasks', fields:[\n" +
  "    {k:'title', label:'标题'}, {k:'agent_id', label:'Agent', value:'yanzhi'}]}\n" +
  "};\n" +
  "function fieldInput(field) {\n" +
  "  let input;\n" +
  "  if (field.type === 'select') {\n" +
  "    input = el('select');\n" +
  "    (field.options || []).forEach((opt) => {\n" +
  "      const option = el('option');\n" +
  "      option.value = opt[0]; option.textContent = opt[1];\n" +
  "      if (opt[0] === field.value) option.selected = true;\n" +
  "      input.appendChild(option);\n" +
  "    });\n" +
  "  } else {\n" +
  "    input = el('input');\n" +
  "    input.value = field.value === undefined ? '' : field.value;\n" +
  "    if (field.type === 'password') { input.type = 'password'; input.autocomplete = 'new-password'; }\n" +
  "  }\n" +
  "  return input;\n" +
  "}\n" +
  "function inputRow(prefix, field) {\n" +
  "  const wrap = el('div', 'field');\n" +
  "  wrap.appendChild(el('label', null, field.label));\n" +
  "  const input = fieldInput(field);\n" +
  "  input.id = prefix + '-' + field.k;\n" +
  "  wrap.appendChild(input);\n" +
  "  return wrap;\n" +
  "}\n" +
  "function renderCreate(page) {\n" +
  "  const spec = CREATES[page];\n" +
  "  if (!spec) return null;\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, spec.title));\n" +
  "  spec.fields.forEach((field) => card.appendChild(inputRow('create-' + page, field)));\n" +
  "  if (page === 'connection') {\n" +
  "    const sel = card.querySelector('#create-connection-protocol');\n" +
  "    const url = card.querySelector('#create-connection-base_url');\n" +
  "    const applyHint = () => { if (url && sel) url.placeholder = BASE_URL_HINTS[sel.value] || ''; };\n" +
  "    if (sel) { sel.addEventListener('change', applyHint); applyHint(); }\n" +
  "    card.appendChild(renderDiscover(page));\n" +
  "  }\n" +
  "  const actions = el('div', 'row');\n" +
  "  const submit = el('button', 'btn primary', '保存');\n" +
  "  submit.addEventListener('click', async () => {\n" +
  "    const payload = {};\n" +
  "    spec.fields.forEach((field) => { payload[field.k] = $('create-' + page + '-' + field.k).value; });\n" +
  "    const result = await api(spec.endpoint, { method:'POST', body: JSON.stringify(payload) });\n" +
  "    if (result.data && result.data.ok) { show(page); }\n" +
  "    else { alert('失败：' + ((result.data && result.data.error) || result.status)); }\n" +
  "  });\n" +
  "  actions.appendChild(submit);\n" +
  "  card.appendChild(actions);\n" +
  "  return card;\n" +
  "}\n" +
  "function renderDiscover(page) {\n" +
  "  const wrap = el('div', 'field');\n" +
  "  const row = el('div', 'row');\n" +
  "  const btn = el('button', 'btn', '发现模型');\n" +
  "  btn.type = 'button';\n" +
  "  const status = el('span', 'empty', '');\n" +
  "  row.appendChild(btn); row.appendChild(status);\n" +
  "  wrap.appendChild(row);\n" +
  "  const list = el('div'); list.id = 'discover-list-' + page;\n" +
  "  wrap.appendChild(list);\n" +
  "  const syncModels = () => {\n" +
  "    const checked = [...list.querySelectorAll('input[type=checkbox]:checked')].map((c) => c.value);\n" +
  "    const box = $('create-' + page + '-models');\n" +
  "    if (box) box.value = checked.join(',');\n" +
  "  };\n" +
  "  btn.addEventListener('click', async () => {\n" +
  "    status.textContent = '请求中…';\n" +
  "    const val = (k) => { const n = $('create-' + page + '-' + k); return n ? n.value : ''; };\n" +
  "    const payload = { base_url: val('base_url'), api_key: val('api_key'), protocol: val('protocol'), key_ref: val('name') ? val('name') + '_key' : '' };\n" +
  "    const result = await api('/api/providers/discover', { method:'POST', body: JSON.stringify(payload) });\n" +
  "    clear(list);\n" +
  "    if (!result.data || !result.data.ok) { status.textContent = '失败：' + ((result.data && result.data.error) || result.status); return; }\n" +
  "    const models = result.data.data || [];\n" +
  "    status.textContent = '共 ' + models.length + ' 个模型';\n" +
  "    if (models.length === 0) { list.appendChild(el('div', 'empty', '上游没有返回模型')); return; }\n" +
  "    const current = (val('models') || '').split(',').map((x) => x.trim()).filter(Boolean);\n" +
  "    models.forEach((id) => {\n" +
  "      const label = el('label', 'row');\n" +
  "      const cb = el('input'); cb.type = 'checkbox'; cb.value = id;\n" +
  "      if (current.indexOf(id) >= 0) cb.checked = true;\n" +
  "      cb.addEventListener('change', syncModels);\n" +
  "      label.appendChild(cb); label.appendChild(el('span', 'mono', id));\n" +
  "      list.appendChild(label);\n" +
  "    });\n" +
  "    syncModels();\n" +
  "  });\n" +
  "  return wrap;\n" +
  "}" +
  "function renderAgents(agents) {\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, '管理 Agent / 人格'));\n" +
  "  if (!agents.length) { card.appendChild(el('div', 'empty', '暂无 Agent，先在上方新建')); return card; }\n" +
  "  const row1 = el('div', 'row');\n" +
  "  const sel = el('select'); sel.id = 'agent-sel';\n" +
  "  agents.forEach((a) => { const o = el('option'); o.value = a.id; o.textContent = a.id + '（' + a.name + '）'; sel.appendChild(o); });\n" +
  "  const fileSel = el('select'); fileSel.id = 'persona-file';\n" +
  "  ['AGENTS.md', 'SOUL.md', 'USER.md', 'boot.md'].forEach((f) => { const o = el('option'); o.value = f; o.textContent = f; fileSel.appendChild(o); });\n" +
  "  row1.appendChild(sel); row1.appendChild(fileSel);\n" +
  "  card.appendChild(row1);\n" +
  "  const ta = el('textarea'); ta.id = 'persona-content'; ta.rows = 10;\n" +
  "  card.appendChild(ta);\n" +
  "  const status = el('div', 'hint', '');\n" +
  "  card.appendChild(status);\n" +
  "  const load = async () => {\n" +
  "    status.textContent = '加载中…';\n" +
  "    const r = await api('/api/agents/persona?agent_id=' + encodeURIComponent(sel.value) + '&file=' + encodeURIComponent(fileSel.value));\n" +
  "    if (r.data && r.data.ok) { ta.value = r.data.data || ''; status.textContent = '已加载 ' + sel.value + ' / ' + fileSel.value; }\n" +
  "    else { status.textContent = '加载失败：' + ((r.data && r.data.error) || r.status); }\n" +
  "  };\n" +
  "  sel.addEventListener('change', load);\n" +
  "  fileSel.addEventListener('change', load);\n" +
  "  const row2 = el('div', 'row');\n" +
  "  const save = el('button', 'btn primary', '保存人格');\n" +
  "  save.addEventListener('click', async () => {\n" +
  "    const r = await api('/api/agents/persona', { method: 'POST', body: JSON.stringify({ agent_id: sel.value, file: fileSel.value, content: ta.value }) });\n" +
  "    status.textContent = (r.data && r.data.ok) ? '已保存，下一轮对话生效' : ('保存失败：' + ((r.data && r.data.error) || r.status));\n" +
  "  });\n" +
  "  const renameInput = el('input'); renameInput.placeholder = '新显示名称'; renameInput.id = 'agent-rename';\n" +
  "  const renameBtn = el('button', 'btn', '重命名');\n" +
  "  renameBtn.addEventListener('click', async () => {\n" +
  "    const r = await api('/api/agents/update', { method: 'POST', body: JSON.stringify({ id: sel.value, name: renameInput.value }) });\n" +
  "    if (r.data && r.data.ok) { show('agents'); } else { status.textContent = '重命名失败'; }\n" +
  "  });\n" +
  "  const delBtn = el('button', 'btn', '删除');\n" +
  "  delBtn.addEventListener('click', async () => {\n" +
  "    if (!confirm('删除 Agent「' + sel.value + '」及其人格目录？')) return;\n" +
  "    const r = await api('/api/agents/delete', { method: 'POST', body: JSON.stringify({ id: sel.value }) });\n" +
  "    if (r.data && r.data.ok) { show('agents'); } else { status.textContent = '删除失败'; }\n" +
  "  });\n" +
  "  row2.appendChild(save); row2.appendChild(renameInput); row2.appendChild(renameBtn); row2.appendChild(delBtn);\n" +
  "  card.appendChild(row2);\n" +
  "  load();\n" +
  "  return card;\n" +
  "}\n" +
  "function renderTerminal() {\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, '终端（WebSocket PTY）'));\n" +
  "  const status = el('div', 'hint', '未连接：点「连接」启动一个 bash 会话');\n" +
  "  card.appendChild(status);\n" +
  "  const out = el('pre', 'mono');\n" +
  "  out.style.maxHeight = '320px'; out.style.minHeight = '120px'; out.style.overflow = 'auto';\n" +
  "  out.style.whiteSpace = 'pre-wrap'; out.style.background = '#141414';\n" +
  "  out.style.padding = '10px'; out.style.borderRadius = '8px';\n" +
  "  card.appendChild(out);\n" +
  "  const row = el('div', 'row');\n" +
  "  const input = el('input'); input.id = 'term-input'; input.placeholder = '输入命令，回车发送';\n" +
  "  const send = el('button', 'btn primary', '发送');\n" +
  "  const connect = el('button', 'btn', '连接');\n" +
  "  const disconnect = el('button', 'btn', '断开');\n" +
  "  row.appendChild(input); row.appendChild(send); row.appendChild(connect); row.appendChild(disconnect);\n" +
  "  card.appendChild(row);\n" +
  "  let ws = null; let sid = ''; let timer = null;\n" +
  "  const append = (text) => { out.textContent += text; out.scrollTop = out.scrollHeight; };\n" +
  "  const stopPoll = () => { if (timer) { clearInterval(timer); timer = null; } };\n" +
  "  const cleanup = () => { stopPoll(); if (ws) { try { ws.close(); } catch (e) {} ws = null; } sid = ''; };\n" +
  "  window.__termCleanup = cleanup;\n" +
  "  connect.addEventListener('click', () => {\n" +
  "    cleanup(); out.textContent = '';\n" +
  "    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';\n" +
  "    ws = new WebSocket(proto + '//' + location.host + '/ws/terminal');\n" +
  "    status.textContent = '连接中…';\n" +
  "    ws.onopen = () => { ws.send(JSON.stringify({ op: 'spawn', cmd: 'bash' })); };\n" +
  "    ws.onmessage = (ev) => {\n" +
  "      let msg = null; try { msg = JSON.parse(ev.data); } catch (e) { return; }\n" +
  "      if (!msg || !msg.ok) { status.textContent = '失败：' + ((msg && msg.error) || 'unknown'); return; }\n" +
  "      if (msg.data && msg.data.id) {\n" +
  "        sid = msg.data.id;\n" +
  "        status.textContent = '已连接：' + sid + '（pid ' + msg.data.pid + '）';\n" +
  "        stopPoll();\n" +
  "        timer = setInterval(() => { if (ws && ws.readyState === 1 && sid) ws.send(JSON.stringify({ op: 'read', id: sid })); }, 300);\n" +
  "      } else if (typeof msg.data === 'string' && msg.data !== '') {\n" +
  "        append(msg.data);\n" +
  "      }\n" +
  "    };\n" +
  "    ws.onclose = () => { stopPoll(); status.textContent = '已断开'; };\n" +
  "    ws.onerror = () => { status.textContent = '连接出错'; };\n" +
  "  });\n" +
  "  const sendInput = () => {\n" +
  "    if (!ws || ws.readyState !== 1 || !sid) { status.textContent = '先点「连接」'; return; }\n" +
  "    const text = input.value;\n" +
  "    if (text === '') return;\n" +
  "    ws.send(JSON.stringify({ op: 'input', id: sid, data: text + '\\n' }));\n" +
  "    input.value = '';\n" +
  "  };\n" +
  "  send.addEventListener('click', sendInput);\n" +
  "  input.addEventListener('keydown', (ev) => { if (ev.key === 'Enter') { ev.preventDefault(); sendInput(); } });\n" +
  "  disconnect.addEventListener('click', () => {\n" +
  "    if (ws && ws.readyState === 1 && sid) ws.send(JSON.stringify({ op: 'close', id: sid }));\n" +
  "    cleanup(); status.textContent = '已断开';\n" +
  "  });\n" +
  "  return card;\n" +
  "}\n" +
  "function renderFiles() {\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, '文件管理'));\n" +
  "  let cur = ''; let openPath = null;\n" +
  "  const bar = el('div', 'row');\n" +
  "  const pathLabel = el('span', 'mono fm-path');\n" +
  "  const upBtn = el('button', 'btn', '上级');\n" +
  "  const newFile = el('button', 'btn', '新建文件');\n" +
  "  const newDir = el('button', 'btn', '新建文件夹');\n" +
  "  bar.appendChild(pathLabel); bar.appendChild(upBtn); bar.appendChild(newFile); bar.appendChild(newDir);\n" +
  "  card.appendChild(bar);\n" +
  "  const list = el('div', 'fm-list');\n" +
  "  card.appendChild(list);\n" +
  "  const editor = el('div', 'fm-editor'); editor.style.display = 'none';\n" +
  "  const edTitle = el('div', 'mono fm-title');\n" +
  "  const ta = el('textarea'); ta.id = 'fm-content'; ta.rows = 12;\n" +
  "  const edRow = el('div', 'row');\n" +
  "  const saveBtn = el('button', 'btn primary', '保存');\n" +
  "  const delBtn = el('button', 'btn', '删除');\n" +
  "  const closeBtn = el('button', 'btn', '关闭');\n" +
  "  edRow.appendChild(saveBtn); edRow.appendChild(delBtn); edRow.appendChild(closeBtn);\n" +
  "  editor.appendChild(edTitle); editor.appendChild(ta); editor.appendChild(edRow);\n" +
  "  card.appendChild(editor);\n" +
  "  const join = (name) => cur ? cur + '/' + name : name;\n" +
  "  const load = async () => {\n" +
  "    pathLabel.textContent = '/' + cur;\n" +
  "    clear(list);\n" +
  "    const r = await api('/api/files?path=' + encodeURIComponent(cur));\n" +
  "    if (!r.data || !r.data.ok) { list.appendChild(el('div', 'err', '读取失败')); return; }\n" +
  "    const entries = (r.data.data || []).slice();\n" +
  "    entries.sort((a, b) => ((b.is_dir ? 1 : 0) - (a.is_dir ? 1 : 0)) || a.name.localeCompare(b.name));\n" +
  "    if (!entries.length) list.appendChild(el('div', 'empty', '（空目录）'));\n" +
  "    entries.forEach((e) => {\n" +
  "      const row = el('div', 'fm-row');\n" +
  "      row.appendChild(el('span', 'fm-icon', e.is_dir ? '目录' : '文件'));\n" +
  "      row.appendChild(el('span', 'fm-name', e.name));\n" +
  "      row.addEventListener('click', () => { if (e.is_dir) { cur = join(e.name); openPath = null; editor.style.display = 'none'; load(); } else { openFile(join(e.name)); } });\n" +
  "      list.appendChild(row);\n" +
  "    });\n" +
  "  };\n" +
  "  const openFile = async (p) => {\n" +
  "    const r = await api('/api/files/read?path=' + encodeURIComponent(p));\n" +
  "    if (!r.data || !r.data.ok) { alert('读取失败：' + ((r.data && r.data.error) || r.status)); return; }\n" +
  "    openPath = p; edTitle.textContent = p; ta.value = r.data.data || ''; editor.style.display = '';\n" +
  "  };\n" +
  "  upBtn.addEventListener('click', () => { if (!cur) return; const i = cur.lastIndexOf('/'); cur = i >= 0 ? cur.slice(0, i) : ''; openPath = null; editor.style.display = 'none'; load(); });\n" +
  "  newFile.addEventListener('click', async () => { const n = prompt('新文件名'); if (!n) return; const p = join(n); const r = await api('/api/files/write', { method: 'POST', body: JSON.stringify({ path: p, content: '' }) }); if (r.data && r.data.ok) { load(); openFile(p); } else { alert('创建失败'); } });\n" +
  "  newDir.addEventListener('click', async () => { const n = prompt('新文件夹名'); if (!n) return; const r = await api('/api/files/mkdir', { method: 'POST', body: JSON.stringify({ path: join(n) }) }); if (r.data && r.data.ok) { load(); } else { alert('创建失败'); } });\n" +
  "  saveBtn.addEventListener('click', async () => { if (!openPath) return; const r = await api('/api/files/write', { method: 'POST', body: JSON.stringify({ path: openPath, content: ta.value }) }); alert(r.data && r.data.ok ? '已保存' : '保存失败'); });\n" +
  "  delBtn.addEventListener('click', async () => { if (!openPath) return; if (!confirm('删除 ' + openPath + '？')) return; const r = await api('/api/files/delete', { method: 'POST', body: JSON.stringify({ path: openPath }) }); if (r.data && r.data.ok) { openPath = null; editor.style.display = 'none'; load(); } else { alert('删除失败'); } });\n" +
  "  closeBtn.addEventListener('click', () => { openPath = null; editor.style.display = 'none'; });\n" +
  "  load();\n" +
  "  return card;\n" +
  "}\n" +
  "function renderMcpPanel() {\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, 'MCP Servers'));\n" +
  "  const listBox = el('div', 'cap-list');\n" +
  "  card.appendChild(listBox);\n" +
  "  const form = el('div', 'cap-form');\n" +
  "  const name = el('input'); name.placeholder = '名称（如 filesystem）';\n" +
  "  const transport = el('select'); [['stdio','stdio'],['http','http']].forEach((o) => { const op = el('option'); op.value = o[0]; op.textContent = o[1]; transport.appendChild(op); });\n" +
  "  const command = el('input'); command.placeholder = 'stdio: 命令（如 npx）';\n" +
  "  const args = el('input'); args.placeholder = 'stdio: 参数（空格或逗号分隔）';\n" +
  "  const url = el('input'); url.placeholder = 'http: 地址（如 https://host/mcp）';\n" +
  "  const headers = el('textarea'); headers.rows = 2; headers.placeholder = 'http: 请求头，每行 Key: Value';\n" +
  "  const risk = el('select'); [['read','read'],['write','write'],['dangerous','dangerous']].forEach((o) => { const op = el('option'); op.value = o[0]; op.textContent = o[1]; risk.appendChild(op); });\n" +
  "  const saveBtn = el('button', 'btn primary', '保存 MCP');\n" +
  "  const status = el('div', 'hint', '');\n" +
  "  [[name,'名称'],[transport,'传输'],[command,'命令'],[args,'参数'],[url,'URL'],[headers,'请求头'],[risk,'风险']].forEach((pair) => {\n" +
  "    const [input, label] = pair; const wrap = el('div', 'field'); wrap.appendChild(el('label', null, label)); wrap.appendChild(input); form.appendChild(wrap);\n" +
  "  });\n" +
  "  form.appendChild(saveBtn); form.appendChild(status);\n" +
  "  card.appendChild(form);\n" +
  "  const load = async () => {\n" +
  "    clear(listBox);\n" +
  "    const r = await api('/api/mcp');\n" +
  "    if (!r.data || !r.data.ok) { listBox.appendChild(el('div', 'err', '读取 MCP 列表失败')); return; }\n" +
  "    const rows = r.data.data || [];\n" +
  "    if (!rows.length) { listBox.appendChild(el('div', 'empty', '还没有 MCP Server')); return; }\n" +
  "    rows.forEach((row) => {\n" +
  "      const line = el('div', 'cap-row');\n" +
  "      line.appendChild(el('span', 'cap-name', row.name));\n" +
  "      line.appendChild(el('span', 'mono', row.transport + (row.transport === 'http' ? ' ' + row.url : ' ' + row.command)));\n" +
  "      const test = el('button', 'btn', '测试');\n" +
  "      test.addEventListener('click', async () => {\n" +
  "        test.disabled = true; test.textContent = '测试中…';\n" +
  "        const tr = await api('/api/mcp/test', { method:'POST', body: JSON.stringify({ name: row.name }) });\n" +
  "        test.disabled = false; test.textContent = '测试';\n" +
  "        if (tr.data && tr.data.ok) { const tools = tr.data.data || []; status.textContent = row.name + ' 可用，工具 ' + tools.length + ' 个：' + tools.join(', '); }\n" +
  "        else { status.textContent = row.name + ' 失败：' + ((tr.data && tr.data.error) || tr.status); }\n" +
  "      });\n" +
  "      const del = el('button', 'btn', '删除');\n" +
  "      del.addEventListener('click', async () => {\n" +
  "        if (!confirm('删除 MCP Server「' + row.name + '」？')) return;\n" +
  "        const dr = await api('/api/mcp/delete', { method:'POST', body: JSON.stringify({ name: row.name }) });\n" +
  "        if (dr.data && dr.data.ok) load(); else status.textContent = '删除失败';\n" +
  "      });\n" +
  "      line.appendChild(test); line.appendChild(del);\n" +
  "      listBox.appendChild(line);\n" +
  "    });\n" +
  "  };\n" +
  "  saveBtn.addEventListener('click', async () => {\n" +
  "    const payload = { name: name.value, transport: transport.value, command: command.value, args: args.value, url: url.value, headers: headers.value, risk: risk.value };\n" +
  "    const r = await api('/api/mcp', { method:'POST', body: JSON.stringify(payload) });\n" +
  "    if (r.data && r.data.ok) { status.textContent = '已保存'; name.value = ''; load(); } else { status.textContent = '保存失败：' + ((r.data && r.data.error) || r.status); }\n" +
  "  });\n" +
  "  load();\n" +
  "  return card;\n" +
  "}\n" +
  "function renderA2aPanel() {\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, 'A2A 远端 Agent'));\n" +
  "  const self = el('div', 'hint', '');\n" +
  "  card.appendChild(self);\n" +
  "  const listBox = el('div', 'cap-list');\n" +
  "  card.appendChild(listBox);\n" +
  "  const name = el('input'); name.placeholder = '名称（如 peer1）';\n" +
  "  const base = el('input'); base.placeholder = 'base_url（如 https://peer.example.com）';\n" +
  "  const saveBtn = el('button', 'btn primary', '保存 A2A');\n" +
  "  const status = el('div', 'hint', '');\n" +
  "  const form = el('div', 'cap-form');\n" +
  "  [[name,'名称'],[base,'base_url']].forEach((pair) => { const [input, label] = pair; const wrap = el('div', 'field'); wrap.appendChild(el('label', null, label)); wrap.appendChild(input); form.appendChild(wrap); });\n" +
  "  form.appendChild(saveBtn); form.appendChild(status);\n" +
  "  card.appendChild(form);\n" +
  "  const origin = location.origin;\n" +
  "  self.textContent = '本机 A2A 端点：' + origin + '/a2a（Agent Card：' + origin + '/.well-known/agent-card.json）';\n" +
  "  const tokenRow = el('div', 'row');\n" +
  "  const tokenLabel = el('span', 'mono cap-token', '');\n" +
  "  const tokenBtn = el('button', 'btn', '显示 A2A token');\n" +
  "  tokenBtn.addEventListener('click', async () => {\n" +
  "    const tr = await api('/api/a2a/token');\n" +
  "    if (tr.data && tr.data.ok) { tokenLabel.textContent = (tr.data.data || {}).token || ''; } else { tokenLabel.textContent = '读取失败'; }\n" +
  "  });\n" +
  "  tokenRow.appendChild(tokenBtn); tokenRow.appendChild(tokenLabel);\n" +
  "  card.appendChild(tokenRow);\n" +
  "  const load = async () => {\n" +
  "    clear(listBox);\n" +
  "    const r = await api('/api/a2a');\n" +
  "    if (!r.data || !r.data.ok) { listBox.appendChild(el('div', 'err', '读取 A2A 列表失败')); return; }\n" +
  "    const rows = r.data.data || [];\n" +
  "    if (!rows.length) { listBox.appendChild(el('div', 'empty', '还没有远端 A2A Agent')); return; }\n" +
  "    rows.forEach((row) => {\n" +
  "      const line = el('div', 'cap-row');\n" +
  "      line.appendChild(el('span', 'cap-name', row.name));\n" +
  "      line.appendChild(el('span', 'mono', row.base_url));\n" +
  "      const test = el('button', 'btn', '测试');\n" +
  "      test.addEventListener('click', async () => {\n" +
  "        test.disabled = true; test.textContent = '测试中…';\n" +
  "        const tr = await api('/api/a2a/test', { method:'POST', body: JSON.stringify({ name: row.name }) });\n" +
  "        test.disabled = false; test.textContent = '测试';\n" +
  "        if (tr.data && tr.data.ok) { const c = tr.data.data || {}; status.textContent = row.name + ' 可用：' + (c.name || '') + ' v' + (c.version || '') + ' 技能 ' + ((c.skills || []).length); }\n" +
  "        else { status.textContent = row.name + ' 失败：' + ((tr.data && tr.data.error) || tr.status); }\n" +
  "      });\n" +
  "      const del = el('button', 'btn', '删除');\n" +
  "      del.addEventListener('click', async () => {\n" +
  "        if (!confirm('删除 A2A Agent「' + row.name + '」？')) return;\n" +
  "        const dr = await api('/api/a2a/delete', { method:'POST', body: JSON.stringify({ name: row.name }) });\n" +
  "        if (dr.data && dr.data.ok) load(); else status.textContent = '删除失败';\n" +
  "      });\n" +
  "      line.appendChild(test); line.appendChild(del);\n" +
  "      listBox.appendChild(line);\n" +
  "    });\n" +
  "  };\n" +
  "  saveBtn.addEventListener('click', async () => {\n" +
  "    const r = await api('/api/a2a', { method:'POST', body: JSON.stringify({ name: name.value, base_url: base.value }) });\n" +
  "    if (r.data && r.data.ok) { status.textContent = '已保存'; name.value = ''; base.value = ''; load(); } else { status.textContent = '保存失败：' + ((r.data && r.data.error) || r.status); }\n" +
  "  });\n" +
  "  load();\n" +
  "  return card;\n" +
  "}\n" +
  "function renderProviders(rows) {\n" +
  "  const wrap = el('div');\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, '已配置的上游（点「编辑」可改配置、重新拉取模型）'));\n" +
  "  const list = el('div', 'cap-list');\n" +
  "  card.appendChild(list);\n" +
  "  const editor = el('div', 'prov-editor'); editor.style.display = 'none';\n" +
  "  card.appendChild(editor);\n" +
  "  if (!Array.isArray(rows) || rows.length === 0) { list.appendChild(el('div', 'empty', '还没有上游，先用上面的表单添加')); }\n" +
  "  (rows || []).forEach((row) => {\n" +
  "    const line = el('div', 'cap-row prov-row');\n" +
  "    line.appendChild(el('span', 'cap-name', row.name));\n" +
  "    line.appendChild(el('span', 'mono prov-meta', row.base_url + ' · ' + row.protocol + ' · 模型 ' + ((row.models || []).length) + ' 个' + (row.has_key ? ' · 有 Key' : ' · 无 Key')));\n" +
  "    const edit = el('button', 'btn', '编辑');\n" +
  "    edit.addEventListener('click', () => openProviderEditor(row, editor, false));\n" +
  "    const reload = el('button', 'btn', '重新拉取');\n" +
  "    reload.addEventListener('click', () => openProviderEditor(row, editor, true));\n" +
  "    const del = el('button', 'btn', '删除');\n" +
  "    del.addEventListener('click', async () => {\n" +
  "      if (!confirm('删除上游「' + row.name + '」？')) return;\n" +
  "      const r = await api('/api/providers', { method: 'DELETE', body: JSON.stringify({ name: row.name }) });\n" +
  "      if (r.data && r.data.ok) { show('connection'); } else { alert('删除失败'); }\n" +
  "    });\n" +
  "    line.appendChild(edit); line.appendChild(reload); line.appendChild(del);\n" +
  "    list.appendChild(line);\n" +
  "  });\n" +
  "  wrap.appendChild(card);\n" +
  "  return wrap;\n" +
  "}\n" +
  "function openProviderEditor(row, box, autoDiscover) {\n" +
  "  clear(box); box.style.display = '';\n" +
  "  const title = el('div', 'prov-title', '编辑上游：' + row.name);\n" +
  "  box.appendChild(title);\n" +
  "  const nameIn = el('input'); nameIn.value = row.name || ''; nameIn.disabled = true; nameIn.title = '名称不可改；要换名请新建后删除旧的';\n" +
  "  box.appendChild(el('div', 'hint', '名称不可改；上方表单是「新增」，这里是「编辑已有上游」'));\n" +
  "  const protoSel = el('select');\n" +
  "  PROTOCOL_OPTIONS.forEach((o) => { const op = el('option'); op.value = o[0]; op.textContent = o[1]; if (o[0] === (row.protocol || 'openai')) op.selected = true; protoSel.appendChild(op); });\n" +
  "  const urlIn = el('input'); urlIn.value = row.base_url || '';\n" +
  "  const keyIn = el('input'); keyIn.type = 'password'; keyIn.autocomplete = 'new-password'; keyIn.placeholder = row.has_key ? '已保存，留空沿用' : '粘贴 API Key';\n" +
  "  [[nameIn,'名称'],[protoSel,'协议'],[urlIn,'服务地址 base_url'],[keyIn,'API Key']].forEach((pair) => {\n" +
  "    const [input, label] = pair; const f = el('div', 'field'); f.appendChild(el('label', null, label)); f.appendChild(input); box.appendChild(f);\n" +
  "  });\n" +
  "  // ---- 模型映射：一行一个，可删可加 ----\n" +
  "  const modelsBox = el('div');\n" +
  "  box.appendChild(modelsBox);\n" +
  "  let models = (row.models || []).slice();\n" +
  "  const renderModels = () => {\n" +
  "    clear(modelsBox);\n" +
  "    modelsBox.appendChild(el('label', null, '模型映射（当前共 ' + models.length + ' 个）'));\n" +
  "    models.forEach((m, i) => {\n" +
  "      const line = el('div', 'model-row');\n" +
  "      const input = el('input'); input.value = m; input.placeholder = '上游模型名';\n" +
  "      input.addEventListener('input', () => { models[i] = input.value; });\n" +
  "      const rm = el('button', 'btn', '移除');\n" +
  "      rm.addEventListener('click', () => { models.splice(i, 1); renderModels(); });\n" +
  "      line.appendChild(input); line.appendChild(rm);\n" +
  "      modelsBox.appendChild(line);\n" +
  "    });\n" +
  "    const add = el('button', 'btn', '＋ 添加模型');\n" +
  "    add.addEventListener('click', () => { models.push(''); renderModels(); });\n" +
  "    modelsBox.appendChild(add);\n" +
  "  };\n" +
  "  renderModels();\n" +
  "  // ---- 发现模型 ----\n" +
  "  const discoverBox = el('div');\n" +
  "  box.appendChild(discoverBox);\n" +
  "  const discover = async () => {\n" +
  "    clear(discoverBox);\n" +
  "    discoverBox.appendChild(el('div', 'hint', '拉取中…'));\n" +
  "    const payload = { base_url: urlIn.value, api_key: keyIn.value, protocol: protoSel.value, key_ref: row.key_ref || '' };\n" +
  "    const r = await api('/api/providers/discover', { method: 'POST', body: JSON.stringify(payload) });\n" +
  "    clear(discoverBox);\n" +
  "    if (!r.data || !r.data.ok) { discoverBox.appendChild(el('div', 'err', '拉取失败：' + ((r.data && r.data.error) || r.status))); return; }\n" +
  "    const all = r.data.data || [];\n" +
  "    discoverBox.appendChild(el('div', 'hint', '上游共 ' + all.length + ' 个模型，勾选加入映射'));\n" +
  "    all.forEach((id) => {\n" +
  "      const label = el('label', 'row');\n" +
  "      const cb = el('input'); cb.type = 'checkbox'; cb.value = id; cb.checked = models.indexOf(id) >= 0;\n" +
  "      cb.addEventListener('change', () => {\n" +
  "        if (cb.checked) { if (models.indexOf(id) < 0) models.push(id); }\n" +
  "        else { models = models.filter((x) => x !== id); }\n" +
  "        renderModels();\n" +
  "      });\n" +
  "      label.appendChild(cb); label.appendChild(el('span', 'mono', id));\n" +
  "      discoverBox.appendChild(label);\n" +
  "    });\n" +
  "  };\n" +
  "  const row2 = el('div', 'row');\n" +
  "  const discoverBtn = el('button', 'btn', '发现模型 / 重新拉取');\n" +
  "  discoverBtn.addEventListener('click', discover);\n" +
  "  const saveBtn = el('button', 'btn primary', '保存');\n" +
  "  const cancelBtn = el('button', 'btn', '取消');\n" +
  "  cancelBtn.addEventListener('click', () => { box.style.display = 'none'; clear(box); });\n" +
  "  saveBtn.addEventListener('click', async () => {\n" +
  "    const payload = { name: nameIn.value, base_url: urlIn.value, protocol: protoSel.value, models: models.filter((m) => m.trim() !== '').join(','), api_key: keyIn.value, key_ref: row.key_ref || '' };\n" +
  "    const r = await api('/api/providers', { method: 'POST', body: JSON.stringify(payload) });\n" +
  "    if (r.data && r.data.ok) { show('connection'); } else { alert('保存失败：' + ((r.data && r.data.error) || r.status)); }\n" +
  "  });\n" +
  "  row2.appendChild(discoverBtn); row2.appendChild(saveBtn); row2.appendChild(cancelBtn);\n" +
  "  box.appendChild(row2);\n" +
  "  if (autoDiscover) { discover(); }\n" +
  "}\n" +
  "function renderDialogue() {\n" +
  "  const card = el('div', 'card chat-card');\n" +
  "  const head = el('div', 'row');\n" +
  "  const agentSel = el('select'); agentSel.id = 'chat-agent';\n" +
  "  const modelSel = el('select'); modelSel.id = 'chat-model'; modelSel.title = '模型';\n" +
  "  const modeSel = el('select'); modeSel.id = 'chat-mode'; modeSel.title = '模式';\n" +
  "  ['companion','work','group','world'].forEach((m) => { const o = el('option'); o.value = m; o.textContent = '模式：' + m; modeSel.appendChild(o); });\n" +
  "  const peer = el('input'); peer.id = 'chat-peer'; peer.value = 'web'; peer.placeholder = '会话对端';\n" +
  "  const newBtn = el('button', 'btn', '新对话');\n" +
  "  const trustWrap = el('label', 'chk');\n" +
  "  const trustCb = el('input'); trustCb.type = 'checkbox'; trustCb.id = 'chat-trust';\n" +
  "  trustWrap.appendChild(trustCb); trustWrap.appendChild(el('span', null, '允许危险工具'));\n" +
  "  trustWrap.title = '勾选后 shell / 出网工具直接执行；不勾则由审批门逐次拦下';\n" +
  "  head.appendChild(agentSel); head.appendChild(modelSel); head.appendChild(modeSel); head.appendChild(peer); head.appendChild(trustWrap); head.appendChild(newBtn);\n" +
  "  card.appendChild(head);\n" +
  "  const wsMeta = document.querySelector('meta[name=\"agent-workspace\"]');\n" +
  "  const caps = el('div', 'toolhint'); caps.id = 'chat-caps';\n" +
  "  caps.textContent = '工具：read_file / write_file / list_dir / search / shell / http_get（后两个是危险工具）· 工作区 ' + ((wsMeta && wsMeta.content) || '（未启用）');\n" +
  "  card.appendChild(caps);\n" +
  "  const log = el('div', 'chat-log'); log.id = 'chat-log';\n" +
  "  card.appendChild(log);\n" +
  "  const comp = el('div', 'chat-composer');\n" +
  "  const input = el('textarea'); input.id = 'chat-input'; input.rows = 2; input.placeholder = '发消息…（Enter 发送，Shift+Enter 换行）';\n" +
  "  const send = el('button', 'btn primary', '发送'); send.id = 'chat-send';\n" +
  "  comp.appendChild(input); comp.appendChild(send);\n" +
  "  card.appendChild(comp);\n" +
  "  let sessionId = null;\n" +
  "  let forceNew = false;\n" +
  "  const attState = { paths: [] };\n" +
  "  renderChatAttachments(comp, attState);\n" +
  "  const bubbleUser = (text) => { const m = el('div', 'msg user'); m.textContent = text; log.appendChild(m); log.scrollTop = log.scrollHeight; return m; };\n" +
  "  const makeBot = () => { const root = el('div', 'msg bot'); const details = el('details', 'think'); details.style.display = 'none'; const summary = el('summary', null, '已思考'); const body = el('div', 'think-body'); details.appendChild(summary); details.appendChild(body); const hint = el('div', 'toolhint'); hint.style.display = 'none'; const answer = el('div', 'answer'); root.appendChild(details); root.appendChild(hint); root.appendChild(answer); log.appendChild(root); log.scrollTop = log.scrollHeight; return { details, summary, body, answer, hint, t0: 0 }; };\n" +
  "  const thinkSecs = (b) => Math.max(1, Math.round((Date.now() - b.t0) / 1000));\n" +
  "  const loadAgents = async () => { const r = await api('/api/agents'); if (r.data && r.data.ok) { (r.data.data || []).forEach((a) => { const o = el('option'); o.value = a.id; o.textContent = a.id; agentSel.appendChild(o); }); } };\n" +
  "  const loadModels = async () => { clear(modelSel); const r = await api('/api/models'); const rows = (r.data && r.data.ok) ? (r.data.data || []) : []; if (!rows.length) { const o = el('option'); o.value = ''; o.textContent = '（未配置模型）'; modelSel.appendChild(o); return; } rows.forEach((m) => { const o = el('option'); o.value = m.provider + '\\u0001' + m.model; o.textContent = m.label || (m.provider + ' · ' + m.model); modelSel.appendChild(o); }); };\n" +
  "  const loadHistory = async () => { clear(log); if (!sessionId) { log.appendChild(el('div', 'empty', '开始新对话')); return; } const r = await api('/api/sessions/messages?id=' + encodeURIComponent(sessionId)); if (r.data && r.data.ok) { (r.data.data || []).forEach((m) => { if (m.role === 'user') { bubbleUser(m.content); } else if (m.role === 'assistant') { const b = makeBot(); if (m.reasoning) { b.details.style.display = ''; b.details.open = false; b.body.textContent = m.reasoning; } b.answer.textContent = m.content; } }); } };\n" +
  "  const pickSession = async () => { forceNew = false; const r = await api('/api/sessions'); if (r.data && r.data.ok) { const list = r.data.data || []; const match = list.find((s) => s.agent_id === agentSel.value && s.peer_id === (peer.value || 'web')); sessionId = match ? match.id : null; } else { sessionId = null; } await loadHistory(); };\n" +
  "  agentSel.addEventListener('change', pickSession);\n" +
  "  peer.addEventListener('change', pickSession);\n" +
  "  newBtn.addEventListener('click', () => { sessionId = null; forceNew = true; clear(log); log.appendChild(el('div', 'empty', '新对话已开始，发消息即可')); });\n" +
  "  const doSend = async () => {\n" +
  "    const text = input.value.trim(); if (!text) return;\n" +
  "    input.value = '';\n" +
  "    bubbleUser(text);\n" +
  "    const bot = makeBot();\n" +
  "    send.disabled = true;\n" +
  "    try {\n" +
  "      const mv = modelSel.value ? modelSel.value.split('\\u0001') : ['', ''];\n" +
  "      const payload = { agent_id: agentSel.value, peer_id: peer.value || 'web', content: text, session_id: sessionId || '', new_session: forceNew, provider: mv[0] || '', model: mv[1] || '', mode: modeSel.value || 'companion', attachments: attState.paths.slice(), trust_tools: !!trustCb.checked };\n" +
  "      const resp = await fetch('/api/chat/stream', { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': csrfToken() }, body: JSON.stringify(payload) });\n" +
  "      if (!resp.ok || !resp.body) { bot.answer.textContent = '失败：' + resp.status; return; }\n" +
  "      const reader = resp.body.getReader(); const dec = new TextDecoder(); let buf = '';\n" +
  "      for (;;) { const rd = await reader.read(); if (rd.done) break; buf += dec.decode(rd.value, { stream: true });\n" +
  "        let idx;\n" +
  "        while ((idx = buf.indexOf('\\n\\n')) >= 0) { const block = buf.slice(0, idx); buf = buf.slice(idx + 2);\n" +
  "          let ev = 'message'; let data = '';\n" +
  "          block.split('\\n').forEach((line) => { if (line.indexOf('event:') === 0) { ev = line.slice(6).trim(); } else if (line.indexOf('data:') === 0) { data = line.slice(5).trim(); } });\n" +
  "          if (!data) continue;\n" +
  "          let j = null; try { j = JSON.parse(data); } catch (e) { continue; }\n" +
  "          if (ev === 'think') { bot.details.style.display = ''; bot.details.open = true; if (!bot.t0) { bot.t0 = Date.now(); } bot.body.textContent += (j.text || ''); log.scrollTop = log.scrollHeight; }\n" +
  "          else if (ev === 'delta') { if (bot.t0 && bot.details.open) { bot.summary.textContent = '已思考（用时 ' + thinkSecs(bot) + ' 秒）'; bot.details.open = false; } bot.answer.textContent += (j.text || ''); log.scrollTop = log.scrollHeight; }\n" +
  "          else if (ev === 'done') { if (bot.t0) { bot.summary.textContent = '已思考（用时 ' + thinkSecs(bot) + ' 秒）'; bot.details.open = false; } if (j.session_id) sessionId = j.session_id; forceNew = false; }\n" +
  "          else if (ev === 'tool') { bot.hint.style.display = ''; bot.hint.textContent = (bot.hint.textContent.indexOf('调用工具') === 0 ? bot.hint.textContent + ' · ' : '调用工具：') + (j.text || ''); log.scrollTop = log.scrollHeight; }\n" +
  "          else if (ev === 'notice') { bot.hint.style.display = ''; bot.hint.textContent = (j.text || ''); }\n" +
  "          else if (ev === 'error') { bot.answer.textContent = '失败：' + (j.error || 'unknown'); }\n" +
  "        }\n" +
  "      }\n" +
  "      if (bot.answer.textContent === '') bot.answer.textContent = '（无回复）';\n" +
  "    } catch (e) { bot.answer.textContent = '请求出错'; }\n" +
  "    finally { send.disabled = false; }\n" +
  "  };\n" +
  "  send.addEventListener('click', doSend);\n" +
  "  input.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); doSend(); } });\n" +
  "  loadAgents().then(loadModels).then(pickSession);\n" +
  "  return card;\n" +
  "}\n" +
  app_js_plugin_host() +
  app_js_tasks() +
  app_js_memories() +
  app_js_system() +
  app_js_chat_extras() +
  "const loginForm = $('login-form');\n" +
  "if (loginForm) {\n" +
  "  loginForm.addEventListener('submit', async (event) => {\n" +
  "    event.preventDefault();\n" +
  "    const msg = $('login-msg');\n" +
  "    msg.textContent = '登录中…';\n" +
  "    const result = await api('/api/login', { method:'POST', body: JSON.stringify({ username: $('username').value, password: $('password').value }) });\n" +
  "    if (result.status === 200 && result.data && result.data.ok) { location.href = '/'; }\n" +
  "    else { msg.textContent = '登录失败：' + ((result.data && result.data.error) || result.status); }\n" +
  "  });\n" +
  "}\n" +
  "const sidebar = document.querySelector('.sidebar');\n" +
  "const scrim = $('scrim');\n" +
  "const closeNav = () => { if (sidebar) sidebar.classList.remove('open'); if (scrim) scrim.classList.remove('on'); };\n" +
  "const openNav = () => { if (sidebar) sidebar.classList.add('open'); if (scrim) scrim.classList.add('on'); };\n" +
  "const navToggle = $('nav-toggle');\n" +
  "if (navToggle) navToggle.addEventListener('click', () => { if (sidebar && sidebar.classList.contains('open')) { closeNav(); } else { openNav(); } });\n" +
  "if (scrim) scrim.addEventListener('click', closeNav);\n" +
  "document.querySelectorAll('.nav li[data-page]').forEach((item) => {\n" +
  "  item.addEventListener('click', () => { show(item.dataset.page); closeNav(); });\n" +
  "});\n" +
  "const logout = $('logout');\n" +
  "if (logout) logout.addEventListener('click', async () => { closeNav(); await api('/api/logout', { method:'POST' }); location.href = '/'; });\n" +
  "const refresh = $('refresh');\n" +
  "if (refresh) refresh.addEventListener('click', () => { const active = document.querySelector('.nav li.active'); show(active ? active.dataset.page : 'overview'); });\n" +
  "if ($('content')) show('overview');\n" +
  // ---- 初始化向导 ----
  "const WIZARD_FIELDS = {\n" +
  "  admin: [{k:'username', label:'用户名', value:'admin'}, {k:'password', label:'新密码（至少 6 位）', type:'password'}],\n" +
  "  agent: [{k:'id', label:'Agent ID', value:'yanzhi'}, {k:'name', label:'显示名称', value:'研心'}],\n" +
  "  model: [{k:'name', label:'上游名称', value:'default'}, {k:'protocol', label:'协议', type:'select', value:'openai', options:PROTOCOL_OPTIONS}, {k:'base_url', label:'base_url'}, {k:'api_key', label:'API Key（粘贴后加密保存，不回显）', type:'password'}, {k:'models', label:'模型名（逗号分隔）'}],\n" +
  "  pack: [],\n" +
  "  channel: [{k:'id', label:'账号 ID（留空=跳过）'}, {k:'protocol', label:'协议（milky / onebot11）'}, {k:'endpoint', label:'endpoint'}, {k:'agent', label:'绑定 Agent'}],\n" +
  "  world: [{k:'template', label:'世界模板', value:'default'}],\n" +
  "  complete: []\n" +
  "};\n" +
  "const WIZARD_ORDER = ['admin','agent','model','pack','channel','world','complete'];\n" +
  "let wizardState = null;\n" +
  "let wizardStep = 'admin';\n" +
  "function renderWizardSteps() {\n" +
  "  const box = $('steps');\n" +
  "  if (!box) return;\n" +
  "  clear(box);\n" +
  "  WIZARD_ORDER.forEach((id, index) => {\n" +
  "    const span = el('span', id === wizardStep ? 'on' : '', String(index + 1) + '. ' + id);\n" +
  "    box.appendChild(span);\n" +
  "  });\n" +
  "}\n" +
  "function renderWizardBody() {\n" +
  "  const body = $('step-body');\n" +
  "  if (!body) return;\n" +
  "  clear(body);\n" +
  "  const fields = WIZARD_FIELDS[wizardStep] || [];\n" +
  "  if (fields.length === 0) {\n" +
  "    const done = wizardState && wizardState.completed;\n" +
  "    body.appendChild(el('div', 'empty', done ? '初始化已完成。' : '这一步没有需要填的内容，点「下一步」继续。'));\n" +
  "    return;\n" +
  "  }\n" +
  "  fields.forEach((field) => {\n" +
  "    const wrap = el('div', 'field');\n" +
  "    wrap.appendChild(el('label', null, field.label));\n" +
  "    const input = fieldInput(field);\n" +
  "    input.id = 'wz-' + field.k;\n" +
  "    wrap.appendChild(input);\n" +
  "    body.appendChild(wrap);\n" +
  "  });\n" +
  "  if (wizardStep === 'model') {\n" +
  "    const sel = $('wz-protocol');\n" +
  "    const url = $('wz-base_url');\n" +
  "    const applyHint = () => { if (url && sel) url.placeholder = BASE_URL_HINTS[sel.value] || ''; };\n" +
  "    if (sel) { sel.addEventListener('change', applyHint); applyHint(); }\n" +
  "  }\n" +
  "}\n" +
  "function wizardPayload() {\n" +
  "  const payload = { step: wizardStep };\n" +
  "  (WIZARD_FIELDS[wizardStep] || []).forEach((field) => {\n" +
  "    const node = $('wz-' + field.k);\n" +
  "    payload[field.k] = node ? node.value : '';\n" +
  "  });\n" +
  "  return payload;\n" +
  "}\n" +
  "function wizardMessage(text, isError) {\n" +
  "  const msg = $('wizard-msg');\n" +
  "  if (!msg) return;\n" +
  "  msg.className = 'hint' + (isError ? ' err' : '');\n" +
  "  msg.textContent = text;\n" +
  "}\n" +
  "async function wizardGo(step) {\n" +
  "  wizardStep = step;\n" +
  "  renderWizardSteps();\n" +
  "  renderWizardBody();\n" +
  "}\n" +
  "async function wizardLoad() {\n" +
  "  const result = await api('/api/wizard');\n" +
  "  if (result.status === 200 && result.data && result.data.ok) {\n" +
  "    wizardState = result.data.data;\n" +
  "    const nextIndex = Math.max(0, Math.min(WIZARD_ORDER.length - 1, (wizardState.step || 1) - 1));\n" +
  "    wizardGo(WIZARD_ORDER[nextIndex]);\n" +
  "  } else {\n" +
  "    wizardMessage('读取向导状态失败', true);\n" +
  "  }\n" +
  "}\n" +
  "const wizardRoot = $('step-body');\n" +
  "if (wizardRoot) {\n" +
  "  const next = $('next');\n" +
  "  if (next) next.addEventListener('click', async () => {\n" +
  "    wizardMessage('提交中…', false);\n" +
  "    const result = await api('/api/wizard', { method:'POST', body: JSON.stringify(wizardPayload()) });\n" +
  "    if (!result.data || !result.data.ok) {\n" +
  "      wizardMessage('失败：' + ((result.data && result.data.error) || result.status), true);\n" +
  "      return;\n" +
  "    }\n" +
  "    wizardState = result.data.data.state;\n" +
  "    const index = WIZARD_ORDER.indexOf(wizardStep);\n" +
  "    if (wizardStep === 'complete' || index >= WIZARD_ORDER.length - 1) {\n" +
  "      location.href = '/';\n" +
  "      return;\n" +
  "    }\n" +
  "    wizardMessage(result.data.data.message || '已完成', false);\n" +
  "    wizardGo(WIZARD_ORDER[index + 1]);\n" +
  "  });\n" +
  "  const prev = $('prev');\n" +
  "  if (prev) prev.addEventListener('click', () => {\n" +
  "    const index = WIZARD_ORDER.indexOf(wizardStep);\n" +
  "    if (index > 0) wizardGo(WIZARD_ORDER[index - 1]);\n" +
  "  });\n" +
  "  const skip = $('skip');\n" +
  "  if (skip) skip.addEventListener('click', () => {\n" +
  "    const index = WIZARD_ORDER.indexOf(wizardStep);\n" +
  "    if (index >= 0 && index < WIZARD_ORDER.length - 1) wizardGo(WIZARD_ORDER[index + 1]);\n" +
  "  });\n" +
  "  wizardLoad();\n" +
  "}\n"
}

///|
fn method_text(meth : @http.RequestMethod) -> String {
  match meth {
    Get => "GET"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Patch => "PATCH"
    _ => "GET"
  }
}

///|
fn header_value(headers : @http.Headers, name : String) -> String {
  match headers.get(@http.CaseInsensitiveString(name)) {
    Some(value) => value
    None => ""
  }
}

///|
/// 是否还没设置管理员（首次启动）。
fn needs_setup(app : ConsoleApp) -> Bool {
  let counted = app.db.query_int("SELECT COUNT(*) FROM admin_users") catch {
    _ => None
  }
  match counted {
    Some(count) => count == 0L
    None => false
  }
}

///|
/// 纯 HTTP 请求处理（便于单测，不含网络）。
pub async fn handle_http_request(
  app : ConsoleApp,
  method : String,
  path : String,
  headers : @http.Headers,
  body_text : String,
  nonce~ : String = "",
) -> HttpResult raise ConsoleError {
  if path == "/" || path == "/index.html" {
    // 首次启动（还没有管理员）：直接进初始化向导，先把密码设出来。
    if needs_setup(app) {
      return HttpResult::new(
        302,
        "",
        content_type="text/html; charset=utf-8",
        location=Some("/wizard"),
      )
    }
    let cookie = header_value(headers, "cookie")
    let session = match parse_cookie(cookie, "yanxin_session") {
      Some(token) => Some(token)
      None => None
    }
    let authed = match session {
      Some(token) => app.auth.verify_session(token) catch { _ => false }
      None => false
    }
    if authed {
      // 登录后先看向导是否完成：未完成强制跳 /wizard，避免用户进到一个
      // 「总览全是 0、什么都点不动」的空工作台。
      if !is_wizard_completed(app.db) {
        return HttpResult::new(
          302,
          "",
          content_type="text/html; charset=utf-8",
          location=Some("/wizard"),
        )
      }
      let csrf = match session {
        Some(token) => csrf_for_session(token)
        None => ""
      }
      let extra_pages = nav_pages_from_plugins(app.data_dir) catch {
        _ => []
      }
      return HttpResult::new(
        200,
        render_shell(
          csrf~,
          workspace=agent_workspace(app.data_dir),
          nonce~,
          extra_pages~,
        ),
        content_type="text/html; charset=utf-8",
      )
    }
    return HttpResult::new(
      200,
      render_login_with_nonce(nonce),
      content_type="text/html; charset=utf-8",
    )
  }
  // 向导页：已登录才能进（改密码需要会话），但页面本身只做表单渲染。
  if path == "/wizard" {
    let cookie = header_value(headers, "cookie")
    let session = match parse_cookie(cookie, "yanxin_session") {
      Some(token) => Some(token)
      None => None
    }
    let authed = match session {
      Some(token) => app.auth.verify_session(token) catch { _ => false }
      None => false
    }
    // 首次启动允许未登录进向导；已经设过管理员的，必须登录。
    if !authed && !needs_setup(app) {
      return HttpResult::new(
        302,
        "",
        content_type="text/html; charset=utf-8",
        location=Some("/"),
      )
    }
    let csrf = match session {
      Some(token) => csrf_for_session(token)
      None => ""
    }
    return HttpResult::new(
      200,
      render_wizard(csrf~, nonce~),
      content_type="text/html; charset=utf-8",
    )
  }
  if path == "/app.js" {
    return HttpResult::new(
      200,
      app_js(),
      content_type="application/javascript; charset=utf-8",
    )
  }
  if path.has_prefix("/api/") {
    let body = @json.parse(body_text) catch { _ => Json::null() }
    let result = handle_api(
      app,
      method,
      path,
      body,
      cookie=header_value(headers, "cookie"),
      csrf=header_value(headers, "x-csrf-token"),
    ) catch {
      _ => ApiResult::new(500, json_error("internal_error"))
    }
    return HttpResult::new(
      result.status,
      result.body.stringify(),
      set_cookie=result.set_cookie,
    )
  }
  HttpResult::new(404, json_error("not_found").stringify())
}

///|
/// 每次响应生成独立 CSP nonce（W11）；随机源不可用时回退时间摘要。
pub fn csp_nonce() -> String {
  match @env.rand(12) {
    Some(bytes) => to_hex(bytes)
    None => sha256_hex_string("nonce:" + @env.now().to_string() + ":yanxin")[:24].to_owned()
  }
}

///|
/// 把插件页声明转成导航 PageMeta，供页面外壳渲染（W7/W8）。
pub async fn nav_pages_from_plugins(data_dir : String) -> Array[PageMeta] {
  let pages = plugin_page_descriptors(data_dir) catch { _ => return [] }
  let out : Array[PageMeta] = []
  for page in pages {
    out.push(PageMeta::from_json(page))
  }
  out
}

///|
async fn read_request_body(sc : @http.ServerConnection) -> String {
  let result : String? = @async.with_timeout_opt(1000, () => {
    let data = sc.read_all() catch { _ => return "" }
    data.text() catch {
      _ => ""
    }
  })
  match result {
    Some(value) => value
    None => ""
  }
}

///|
/// 发送一个简单 JSON 响应并关闭。
async fn send_simple_response(
  sc : @http.ServerConnection,
  status : Int32,
  body : String,
) -> Unit {
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("Content-Type")] = "application/json; charset=utf-8"
  sc.send_response(status, "OK", extra_headers=headers) catch {
    _ => ()
  }
  sc.write(@utf8.encode(body)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// SSE 端点：认证后发送 `text/event-stream`，订阅真实事件源并持续推送。
///
/// - `logs`：`append_log` 每次写日志都会 publish；
/// - `tasks` / `tasks:<id>`：任务创建 / 取消事件；
/// - `chat` / `chat:<session>`：对话 user / delta / think / done 事件。
///
/// 15 秒无事件发一次心跳；客户端断开后写失败即退出，defer 清理订阅。
async fn serve_sse(
  app : ConsoleApp,
  request : @http.Request,
  sc : @http.ServerConnection,
) -> Unit {
  let token = match
    parse_cookie(header_value(request.headers, "cookie"), "yanxin_session") {
    Some(value) => value
    None => {
      send_simple_response(sc, 401, json_error("unauthorized").stringify())
      return
    }
  }
  let valid = app.auth.verify_session(token) catch { _ => false }
  if !valid {
    send_simple_response(sc, 401, json_error("unauthorized").stringify())
    return
  }
  let channel = sse_channel_for_path(request.path)
  let hub = sse_hub_for(app.data_dir)
  let subscriber = hub.subscribe(channel)
  let queue : @aqueue.Queue[String] = @aqueue.Queue(kind=@aqueue.Kind::Unbounded)
  hub.attach(channel, subscriber, queue)
  defer {
    hub.detach(channel, subscriber)
    hub.unsubscribe(channel, subscriber)
  }
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("Content-Type")] = "text/event-stream"
  headers[@http.CaseInsensitiveString("Cache-Control")] = "no-cache"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => return
  }
  sc.write(
    @utf8.encode(
      format_sse(
        "connected",
        Json::object({ "channel": Json::string(channel) }),
      ),
    ),
  ) catch {
    _ => return
  }
  sc.flush() catch { _ => return }
  let mut beat = 0
  for ;; {
    let incoming : String? = @async.with_timeout_opt(15_000, () => {
      queue.get() catch {
        _ => ""
      }
    })
    match incoming {
      Some(frame) if frame != "" => {
        sc.write(@utf8.encode(frame)) catch { _ => break }
        sc.flush() catch { _ => break }
      }
      Some(_) => break
      None => {
        beat = beat + 1
        sc.write(
          @utf8.encode(
            format_sse(
              "heartbeat",
              Json::object({ "n": Json::number(beat.to_double()) }),
            ),
          ),
        ) catch { _ => break }
        sc.flush() catch { _ => break }
      }
    }
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// WebSocket 终端端点：认证后升级为 WS，按 `{op, id?, data?}` 操作 TerminalBridge。
async fn serve_terminal_ws(
  app : ConsoleApp,
  request : @http.Request,
  sc : @http.ServerConnection,
) -> Unit {
  let token = match
    parse_cookie(header_value(request.headers, "cookie"), "yanxin_session") {
    Some(value) => value
    None => {
      send_simple_response(sc, 401, json_error("unauthorized").stringify())
      return
    }
  }
  let valid = app.auth.verify_session(token) catch { _ => false }
  if !valid {
    send_simple_response(sc, 401, json_error("unauthorized").stringify())
    return
  }
  let ws = @websocket.from_http_server(request, sc) catch { _ => return }
  defer ws.close()
  for ;; {
    let message = ws.recv() catch { _ => return }
    let text = message.read_all().text() catch { _ => continue }
    let payload = @json.parse(text) catch { _ => Json::null() }
    let op = body_string(payload, "op")
    let id = body_string(payload, "id")
    let result = match op {
      "spawn" => {
        // spawn 成功也要包成 {ok, data}，和其它 op 一致；
        // 之前直接回裸 {id,pid}，前端按 ok 字段判断会误报失败。
        let created = Some(app.terminal.spawn(cmd=body_string(payload, "cmd"))) catch {
          _ => None
        }
        match created {
          Some(value) => json_ok(value)
          None => json_error("spawn_failed")
        }
      }
      "input" => {
        app.terminal.write(id, body_string(payload, "data")) catch {
          _ => ()
        }
        json_ok(Json::boolean(true))
      }
      "read" => json_ok(Json::string(app.terminal.read(id) catch { _ => "" }))
      "close" => {
        app.terminal.close(id)
        json_ok(Json::boolean(true))
      }
      _ => json_error("unknown_op")
    }
    ws.send_text(result.stringify()) catch {
      _ => return
    }
  }
}

///|
/// 流式对话端点：POST /api/chat/stream，认证 + CSRF 后以 SSE 逐字推送助手回复。
/// 生产者（run_stream 的同步 on_chunk）把增量推入异步队列，消费者循环写出 SSE。
async fn serve_chat_stream(
  app : ConsoleApp,
  request : @http.Request,
  sc : @http.ServerConnection,
) -> Unit {
  let cookie = header_value(request.headers, "cookie")
  let token = match parse_cookie(cookie, "yanxin_session") {
    Some(value) => value
    None => {
      send_simple_response(sc, 401, json_error("unauthorized").stringify())
      return
    }
  }
  let valid = app.auth.verify_session(token) catch { _ => false }
  if !valid {
    send_simple_response(sc, 401, json_error("unauthorized").stringify())
    return
  }
  if !require_csrf(cookie, header_value(request.headers, "x-csrf-token")) {
    send_simple_response(sc, 403, json_error("csrf_failed").stringify())
    return
  }
  let body = @json.parse(read_request_body(sc)) catch { _ => Json::null() }
  let agent_id = body_string(body, "agent_id")
  let peer_id = body_string(body, "peer_id")
  let content = body_string(body, "content")
  let session_id = body_string(body, "session_id")
  let provider = body_string(body, "provider")
  let model = body_string(body, "model")
  let new_session = body_bool(body, "new_session")
  let trust_tools = body_bool(body, "trust_tools")
  let mode_name = body_string(body, "mode")
  let attachment_paths : Array[String] = []
  match body {
    Object(fields) =>
      match fields.get("attachments") {
        Some(Array(items)) =>
          for item in items {
            match item {
              String(path) => attachment_paths.push(path)
              _ => ()
            }
          }
        _ => ()
      }
    _ => ()
  }
  let prompt = attachment_context(app.data_dir, attachment_paths) catch {
    _ => ""
  }
  let content_with_attachments = content + prompt
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("Content-Type")] = "text/event-stream"
  headers[@http.CaseInsensitiveString("Cache-Control")] = "no-cache"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => return
  }
  let queue : @aqueue.Queue[Json] = @aqueue.Queue(kind=@aqueue.Kind::Unbounded)
  let outcome_ref : Ref[ChatOutcome?] = Ref(None)
  let error_ref : Ref[String?] = Ref(None)
  let push = fn(kind : String, text : String) {
    ignore(
      queue.try_put(
        Json::object({ "kind": Json::string(kind), "text": Json::string(text) }),
      ) catch {
        _ => false
      },
    )
  }
  @async.with_task_group(group => {
    // 每次对话按配置连一次 MCP / A2A，工具随请求生灭。
    let bundle = build_agent_tools(app, group, agent_id~)
    for warning in bundle.warnings {
      push("notice", warning)
    }
    ignore(
      group.spawn(() => {
        defer queue.close()
        let outcome = stream_message(
          app.db,
          app.data_dir,
          agent_id,
          peer_id,
          content_with_attachments,
          fn(delta) { push("delta", delta) },
          fn(think) { push("think", think) },
          on_tool=fn(name) { push("tool", name) },
          tools=bundle.tools,
          session_id~,
          new_session~,
          provider~,
          model~,
          trust_tools~,
          mode_name~,
        ) catch {
          ChatError::ChatError(message~) => {
            error_ref.val = Some(message)
            return
          }
        }
        outcome_ref.val = Some(outcome)
      }),
    )
    for ;; {
      let item = queue.get() catch { _ => break }
      let kind = body_string(item, "kind")
      let text = body_string(item, "text")
      let frame = format_sse(kind, Json::object({ "text": Json::string(text) }))
      sc.write(@utf8.encode(frame)) catch {
        _ => break
      }
      sc.flush() catch {
        _ => break
      }
    }
    (bundle.close)()
  })
  match error_ref.val {
    Some(message) =>
      sc.write(@utf8.encode(format_sse("error", json_error(message)))) catch {
        _ => ()
      }
    None =>
      match outcome_ref.val {
        Some(outcome) =>
          sc.write(@utf8.encode(format_sse("done", outcome.to_json()))) catch {
            _ => ()
          }
        None => ()
      }
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// 提供一次 HTTP 连接服务（测试与 accept 循环共用）。
pub async fn serve_once(app : ConsoleApp, server : @socket.TcpServer) -> Unit {
  let (conn, _addr) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let request = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  let raw_nonce = csp_nonce()
  let nonce = if load_security_settings(app.db).csp_nonce { raw_nonce } else { "" }
  let plugin_frame = request.path.has_prefix("/plugin-pages/")
  if request.path == "/.well-known/agent-card.json" {
    serve_agent_card(app, request, sc)
    return
  }
  if request.path == "/a2a" && method_text(request.meth) == "POST" {
    serve_a2a(app, request, sc)
    return
  }
  if request.path == "/api/chat/stream" && method_text(request.meth) == "POST" {
    serve_chat_stream(app, request, sc)
    return
  }
  if request.path.has_prefix("/api/events/") {
    serve_sse(app, request, sc)
    return
  }
  if request.path.has_prefix("/ws/terminal") {
    serve_terminal_ws(app, request, sc)
    return
  }
  if plugin_frame {
    let cookie = header_value(request.headers, "cookie")
    let authed = require_auth(app, cookie)
    let result = if !authed {
      HttpResult::new(401, json_error("unauthorized").stringify())
    } else {
      let rest = request.path["/plugin-pages/".length():].to_owned()
      let plugin_id = match rest.find("/") {
        Some(index) => rest[:index].to_owned()
        None => rest
      }
      let file = match rest.find("/") {
        Some(index) => rest[index + 1:].to_owned()
        None => ""
      }
      let csrf = match parse_cookie(cookie, "yanxin_session") {
        Some(token) => csrf_for_session(token)
        None => ""
      }
      serve_plugin_page(app, plugin_id, file, nonce, csrf)
    }
    let headers : @http.Headers = Map([])
    for name, value in security_headers(nonce~, plugin_frame=true) {
      headers[@http.CaseInsensitiveString(name)] = value
    }
    headers[@http.CaseInsensitiveString("Content-Type")] = result.content_type
    sc.send_response(result.status, "OK", extra_headers=headers) catch {
      _ => ()
    }
    sc.write(@utf8.encode(result.body)) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
    return
  }
  let body_text = match request.meth {
    Post => read_request_body(sc)
    Put => read_request_body(sc)
    Patch => read_request_body(sc)
    Delete => read_request_body(sc)
    _ => ""
  }
  let result = handle_http_request(
    app,
    method_text(request.meth),
    request.path,
    request.headers,
    body_text,
    nonce~,
  ) catch {
    _ => HttpResult::new(500, json_error("internal_error").stringify())
  }
  let response_headers : @http.Headers = Map([])
  for name, value in security_headers(nonce~) {
    response_headers[@http.CaseInsensitiveString(name)] = value
  }
  response_headers[@http.CaseInsensitiveString("Content-Type")] = result.content_type
  if result.set_cookie is Some(value) {
    response_headers[@http.CaseInsensitiveString("Set-Cookie")] = value
  }
  if result.location is Some(value) {
    response_headers[@http.CaseInsensitiveString("Location")] = value
  }
  sc.send_response(result.status, "OK", extra_headers=response_headers) catch {
    _ => ()
  }
  sc.write(@utf8.encode(result.body)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// 控制台 HTTP 服务循环。
///
/// `reuse_addr=true` 是**必须**的：服务被 systemd 重启时，上一轮
/// accept 过的连接会在监听端口上留下 TIME_WAIT 套接字；没有
/// SO_REUSEADDR 时 bind 直接 EADDRINUSE，表现为「控制台一起就退」。
/// 在宿主机上实测复现过（restart 后 8790 拒绝连接，journal 里是
/// `OSError("@socket.TcpServer::new(): Address already in use")`）。
pub async fn serve(app : ConsoleApp, addr : @socket.Addr) -> Unit {
  let server = @socket.TcpServer(addr, reuse_addr=true)
  // 渠道运行时、调度循环和 HTTP 并列跑：账号连不上不影响控制台，控制台挂了
  // 也不影响已建立的渠道连接（各自 catch，谁都不拖死对方）。
  // 调度循环会按 `scheduled_jobs` 到点触发 Agent（见 scheduler_runtime.mbt）。
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => run_channels(app) catch { _ => () })
    group.spawn_bg(no_wait=true, () => {
      start_scheduler(app) catch { _ => () }
    })
    for ;; {
      serve_once(app, server)
    }
  })
}
