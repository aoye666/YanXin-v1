///|
/// 前端补齐（W6–W10 + M8）：所有 DOM 操作只用 textContent / createElement，
/// 不用 innerHTML、无外链；由 server.mbt 的 app_js() 拼接进 /app.js。

///|
/// 从 `<meta name="nav-meta">` 读取 PageMeta，构建标题表与页面资源映射。
pub fn app_js_nav_meta() -> String {
  "const NAV_META = (function(){\n" +
  "  const m = document.querySelector('meta[name=\"nav-meta\"]');\n" +
  "  if (!m) return [];\n" +
  "  try { return JSON.parse(m.getAttribute('content') || '[]'); } catch (e) { return []; }\n" +
  "})();\n" +
  "NAV_META.forEach((p) => { if (p && p.id) TITLES[p.id] = p.title; });\n" +
  "const VISIBILITIES = ['private','group','world','console'];\n" +
  "const VISIBILITY_LABELS = {private:'私有',group:'群',world:'世界',console:'控制台'};\n"
}

///|
/// W8：插件页面宿主骨架 + postMessage 严格校验 origin 与 source。
pub fn app_js_plugin_host() -> String {
  "function renderPluginPages() {\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, '插件页面'));\n" +
  "  const box = el('div', 'cap-list');\n" +
  "  card.appendChild(box);\n" +
  "  api('/api/plugin-pages').then((r) => {\n" +
  "    if (!r.data || !r.data.ok) { box.appendChild(el('div', 'err', '读取插件页面失败')); return; }\n" +
  "    const pages = r.data.data || [];\n" +
  "    if (!pages.length) { box.appendChild(el('div', 'empty', '暂无插件声明页面')); return; }\n" +
  "    pages.forEach((p) => {\n" +
  "      const line = el('div', 'cap-row');\n" +
  "      line.appendChild(el('span', 'cap-name', p.title || p.id));\n" +
  "      line.appendChild(el('span', 'mono', p.plugin_id + ' · ' + (p.group || '其他')));\n" +
  "      const btn = el('button', 'btn', '打开');\n" +
  "      btn.addEventListener('click', () => show('plugin:' + p.id));\n" +
  "      line.appendChild(btn);\n" +
  "      box.appendChild(line);\n" +
  "    });\n" +
  "  });\n" +
  "  return card;\n" +
  "}\n" +
  "let pluginFrame = null;\n" +
  "function renderPluginPage(id) {\n" +
  "  const card = el('div', 'card');\n" +
  "  card.appendChild(el('h3', null, '插件页面 · ' + id));\n" +
  "  const hint = el('div', 'hint', '等待插件握手…');\n" +
  "  card.appendChild(hint);\n" +
  "  const frame = el('iframe');\n" +
  "  frame.id = 'plugin-frame';\n" +
  "  frame.setAttribute('sandbox', 'allow-scripts');\n" +
  "  frame.style.width = '100%'; frame.style.height = '520px'; frame.style.border = '1px solid #2a2a2a';\n" +
  "  frame.src = '/plugin-pages/' + encodeURIComponent(id) + '/index.html';\n" +
  "  pluginFrame = frame;\n" +
  "  card.appendChild(frame);\n" +
  "  return card;\n" +
  "}\n" +
  "window.addEventListener('message', (ev) => {\n" +
  "  if (ev.origin !== location.origin) return;\n" +
  "  if (!pluginFrame || ev.source !== pluginFrame.contentWindow) return;\n" +
  "  const d = ev.data;\n" +
  "  if (!d || d.type !== 'yanxin-plugin:ready') return;\n" +
  "  pluginFrame.contentWindow.postMessage({ type: 'yanxin-plugin:context', pluginId: d.pluginId, csrf: csrfToken() }, location.origin);\n" +
  "});\n"
}

///|
/// W9：任务恢复与产物。
pub fn app_js_tasks() -> String {
  "function renderTasks() {\n" +
  "  const wrap = el('div');\n" +
  "  const status = el('div', 'hint', '');\n" +
  "  const detail = el('div', 'card'); detail.style.display = 'none';\n" +
  "  api('/api/tasks').then((r) => {\n" +
  "    if (!r.data || !r.data.ok) { wrap.appendChild(el('div', 'err', '读取任务失败')); return; }\n" +
  "    const rows = (r.data.data || []).map((t) => {\n" +
  "      return { id: t.id, title: t.title, state: t.state, agent_id: t.agent_id, 操作: '' };\n" +
  "    });\n" +
  "    const table = renderTable(rows);\n" +
  "    wrap.appendChild(table);\n" +
  "    table.querySelectorAll('tr').forEach((tr) => {\n" +
  "      const first = tr.querySelector('td');\n" +
  "      if (!first) return;\n" +
  "      const id = first.textContent;\n" +
  "      const actions = el('div', 'row');\n" +
  "      const resume = el('button', 'btn', '恢复');\n" +
  "      resume.addEventListener('click', async () => {\n" +
  "        const rr = await api('/api/tasks/resume', { method: 'POST', body: JSON.stringify({ id }) });\n" +
  "        status.textContent = (rr.data && rr.data.ok) ? ('已恢复：' + (rr.data.data.id || id)) : ('恢复失败：' + ((rr.data && rr.data.error) || rr.status));\n" +
  "        show('tasks');\n" +
  "      });\n" +
  "      const artifacts = el('button', 'btn', '产物');\n" +
  "      artifacts.addEventListener('click', async () => {\n" +
  "        const ar = await api('/api/tasks/artifacts?id=' + encodeURIComponent(id));\n" +
  "        clear(detail); detail.style.display = '';\n" +
  "        detail.appendChild(el('h3', null, '任务产物 · ' + id));\n" +
  "        if (!ar.data || !ar.data.ok) { detail.appendChild(el('div', 'err', '读取产物失败')); return; }\n" +
  "        const d = ar.data.data || {};\n" +
  "        detail.appendChild(el('div', 'mono', '工作区：' + (d.workspace || '') + ' · 状态：' + (d.state || '')));\n" +
  "        detail.appendChild(el('div', 'hint', '运行记录 ' + ((d.runs || []).length) + ' 条'));\n" +
  "        detail.appendChild(renderTable(d.runs || []));\n" +
  "        detail.appendChild(el('div', 'hint', '产物文件'));\n" +
  "        detail.appendChild(renderTable(d.artifacts || []));\n" +
  "      });\n" +
  "      actions.appendChild(resume); actions.appendChild(artifacts);\n" +
  "      const last = tr.querySelector('td:last-child');\n" +
  "      if (last) { clear(last); last.appendChild(actions); }\n" +
  "    });\n" +
  "  });\n" +
  "  wrap.appendChild(status); wrap.appendChild(detail);\n" +
  "  return wrap;\n" +
  "}\n"
}

///|
/// M8：记忆页编辑器，可见性下拉含 `console`（与 Visibility::Console 对齐）。
pub fn app_js_memories() -> String {
  "function renderMemories() {\n" +
  "  const wrap = el('div');\n" +
  "  const status = el('div', 'hint', '');\n" +
  "  const form = el('div', 'card');\n" +
  "  form.appendChild(el('h3', null, '记忆编辑（可见性支持 console）'));\n" +
  "  const idInput = el('input'); idInput.placeholder = '记忆 id（留空=新建）'; idInput.id = 'mem-id';\n" +
  "  const content = el('textarea'); content.rows = 3; content.id = 'mem-content'; content.placeholder = '记忆内容';\n" +
  "  const kindSel = el('select'); kindSel.id = 'mem-kind';\n" +
  "  ['fact','preference','event','relationship','profile'].forEach((k) => { const o = el('option'); o.value = k; o.textContent = k; kindSel.appendChild(o); });\n" +
  "  const visSel = el('select'); visSel.id = 'mem-visibility';\n" +
  "  VISIBILITIES.forEach((v) => { const o = el('option'); o.value = v; o.textContent = VISIBILITY_LABELS[v]; visSel.appendChild(o); });\n" +
  "  const imp = el('input'); imp.type = 'number'; imp.value = '50'; imp.id = 'mem-importance';\n" +
  "  [[idInput,'记忆 id'],[content,'内容'],[kindSel,'类型'],[visSel,'可见性'],[imp,'重要度 0–100']].forEach((pair) => {\n" +
  "    const f = el('div', 'field'); f.appendChild(el('label', null, pair[1])); f.appendChild(pair[0]); form.appendChild(f);\n" +
  "  });\n" +
  "  const row = el('div', 'row');\n" +
  "  const save = el('button', 'btn primary', '保存');\n" +
  "  save.addEventListener('click', async () => {\n" +
  "    const payload = { content: content.value, kind: kindSel.value, visibility: visSel.value, importance: Number(imp.value || 50) };\n" +
  "    if (!VISIBILITIES.includes(payload.visibility)) { status.textContent = '非法可见性'; return; }\n" +
  "    const isEdit = idInput.value.trim() !== '';\n" +
  "    if (isEdit) payload.id = idInput.value.trim();\n" +
  "    const r = await api('/api/memories', { method: isEdit ? 'PATCH' : 'POST', body: JSON.stringify(payload) });\n" +
  "    status.textContent = (r.data && r.data.ok) ? '已保存（可见性 ' + payload.visibility + '）' : ('保存失败：' + ((r.data && r.data.error) || r.status));\n" +
  "    if (r.data && r.data.ok) show('memory');\n" +
  "  });\n" +
  "  const del = el('button', 'btn', '删除');\n" +
  "  del.addEventListener('click', async () => {\n" +
  "    if (!idInput.value.trim()) { status.textContent = '先填记忆 id'; return; }\n" +
  "    const r = await api('/api/memories', { method: 'DELETE', body: JSON.stringify({ id: idInput.value.trim() }) });\n" +
  "    status.textContent = (r.data && r.data.ok) ? '已删除' : ('删除失败：' + ((r.data && r.data.error) || r.status));\n" +
  "    if (r.data && r.data.ok) show('memory');\n" +
  "  });\n" +
  "  row.appendChild(save); row.appendChild(del); row.appendChild(status);\n" +
  "  form.appendChild(row);\n" +
  "  wrap.appendChild(form);\n" +
  "  const list = el('div', 'card');\n" +
  "  list.appendChild(el('h3', null, '记忆列表'));\n" +
  "  api('/api/memories').then((r) => {\n" +
  "    if (!r.data || !r.data.ok) { list.appendChild(el('div', 'err', '读取记忆失败')); return; }\n" +
  "    const rows = r.data.data || [];\n" +
  "    list.appendChild(renderTable(rows));\n" +
  "    list.querySelectorAll('tr').forEach((tr) => {\n" +
  "      tr.addEventListener('click', () => {\n" +
  "        const first = tr.querySelector('td');\n" +
  "        if (first && first.textContent) idInput.value = first.textContent;\n" +
  "      });\n" +
  "    });\n" +
  "  });\n" +
  "  wrap.appendChild(list);\n" +
  "  return wrap;\n" +
  "}\n"
}

///|
/// W6：系统设置 / 安全设置 / 备份与恢复。
pub fn app_js_system() -> String {
  "function renderSystem() {\n" +
  "  const wrap = el('div');\n" +
  "  const status = el('div', 'hint', '');\n" +
  "  const settingsCard = el('div', 'card');\n" +
  "  settingsCard.appendChild(el('h3', null, '系统设置'));\n" +
  "  const sysFields = [['name','名称'],['timezone','时区'],['listen','监听地址'],['log_level','日志级别']];\n" +
  "  const sysInputs = {};\n" +
  "  sysFields.forEach((f) => {\n" +
  "    const input = el('input'); input.id = 'sys-' + f[0]; sysInputs[f[0]] = input;\n" +
  "    const row = el('div', 'field'); row.appendChild(el('label', null, f[1])); row.appendChild(input); settingsCard.appendChild(row);\n" +
  "  });\n" +
  "  const sysSave = el('button', 'btn primary', '保存系统设置');\n" +
  "  sysSave.addEventListener('click', async () => {\n" +
  "    const payload = {}; sysFields.forEach((f) => { payload[f[0]] = sysInputs[f[0]].value; });\n" +
  "    const r = await api('/api/settings', { method: 'POST', body: JSON.stringify(payload) });\n" +
  "    status.textContent = (r.data && r.data.ok) ? '系统设置已保存' : ('保存失败：' + ((r.data && r.data.error) || r.status));\n" +
  "  });\n" +
  "  settingsCard.appendChild(sysSave);\n" +
  "  wrap.appendChild(settingsCard);\n" +
  "  const secCard = el('div', 'card');\n" +
  "  secCard.appendChild(el('h3', null, '安全设置'));\n" +
  "  const secFields = [['session_ttl_days','会话有效期（天）'],['login_max_failures','登录失败阈值'],['login_lock_minutes','锁定时长（分钟）']];\n" +
  "  const secInputs = {};\n" +
  "  secFields.forEach((f) => {\n" +
  "    const input = el('input'); input.type = 'number'; input.id = 'sec-' + f[0]; secInputs[f[0]] = input;\n" +
  "    const row = el('div', 'field'); row.appendChild(el('label', null, f[1])); row.appendChild(input); secCard.appendChild(row);\n" +
  "  });\n" +
  "  const cspNonce = el('label', 'chk'); const cspCb = el('input'); cspCb.type = 'checkbox'; cspCb.id = 'sec-csp_nonce';\n" +
  "  cspNonce.appendChild(cspCb); cspNonce.appendChild(el('span', null, 'CSP nonce')); secCard.appendChild(cspNonce);\n" +
  "  const secSave = el('button', 'btn primary', '保存安全设置');\n" +
  "  secSave.addEventListener('click', async () => {\n" +
  "    const payload = { csp_nonce: !!cspCb.checked };\n" +
  "    secFields.forEach((f) => { payload[f[0]] = Number(secInputs[f[0]].value || 0); });\n" +
  "    const r = await api('/api/security', { method: 'POST', body: JSON.stringify(payload) });\n" +
  "    status.textContent = (r.data && r.data.ok) ? '安全设置已保存' : ('保存失败：' + ((r.data && r.data.error) || r.status));\n" +
  "  });\n" +
  "  secCard.appendChild(secSave);\n" +
  "  wrap.appendChild(secCard);\n" +
  "  const bakCard = el('div', 'card');\n" +
  "  bakCard.appendChild(el('h3', null, '备份与恢复'));\n" +
  "  const bakList = el('div', 'cap-list'); bakCard.appendChild(bakList);\n" +
  "  const bakName = el('input'); bakName.id = 'backup-name'; bakName.placeholder = '备份名（可留空自动生成）';\n" +
  "  const bakRow = el('div', 'row');\n" +
  "  const bakCreate = el('button', 'btn primary', '创建备份');\n" +
  "  bakCreate.addEventListener('click', async () => {\n" +
  "    const r = await api('/api/backups', { method: 'POST', body: JSON.stringify({ name: bakName.value }) });\n" +
  "    status.textContent = (r.data && r.data.ok) ? ('已创建备份：' + (r.data.data.name || '')) : ('备份失败：' + ((r.data && r.data.error) || r.status));\n" +
  "    loadBackups();\n" +
  "  });\n" +
  "  bakRow.appendChild(bakName); bakRow.appendChild(bakCreate);\n" +
  "  bakCard.appendChild(bakRow);\n" +
  "  const loadBackups = async () => {\n" +
  "    clear(bakList);\n" +
  "    const r = await api('/api/backups');\n" +
  "    if (!r.data || !r.data.ok) { bakList.appendChild(el('div', 'err', '读取备份失败')); return; }\n" +
  "    const rows = r.data.data || [];\n" +
  "    if (!rows.length) { bakList.appendChild(el('div', 'empty', '暂无备份')); return; }\n" +
  "    rows.forEach((b) => {\n" +
  "      const line = el('div', 'cap-row');\n" +
  "      line.appendChild(el('span', 'cap-name', b.name));\n" +
  "      line.appendChild(el('span', 'mono', b.created_at || ''));\n" +
  "      const restore = el('button', 'btn', '恢复');\n" +
  "      restore.addEventListener('click', async () => {\n" +
  "        const rr = await api('/api/backups/restore', { method: 'POST', body: JSON.stringify({ name: b.name }) });\n" +
  "        status.textContent = (rr.data && rr.data.ok) ? ('已恢复到 ' + rr.data.data.target) : ('恢复失败：' + ((rr.data && rr.data.error) || rr.status));\n" +
  "      });\n" +
  "      line.appendChild(restore);\n" +
  "      bakList.appendChild(line);\n" +
  "    });\n" +
  "  };\n" +
  "  wrap.appendChild(bakCard); wrap.appendChild(status);\n" +
  "  Promise.all([api('/api/settings'), api('/api/security')]).then((rs) => {\n" +
  "    const s = (rs[0].data && rs[0].data.ok) ? (rs[0].data.data || {}) : {};\n" +
  "    const sec = (rs[1].data && rs[1].data.ok) ? (rs[1].data.data || {}) : {};\n" +
  "    sysFields.forEach((f) => { sysInputs[f[0]].value = s[f[0]] || ''; });\n" +
  "    secFields.forEach((f) => { secInputs[f[0]].value = sec[f[0]] || ''; });\n" +
  "    cspCb.checked = !!sec.csp_nonce;\n" +
  "  });\n" +
  "  loadBackups();\n" +
  "  return wrap;\n" +
  "}\n"
}

///|
/// W10：对话页模式切换与附件上传。
pub fn app_js_chat_extras() -> String {
  "function renderChatAttachments(comp, state) {\n" +
  "  const picker = el('input'); picker.type = 'file'; picker.id = 'chat-file';\n" +
  "  const attRow = el('div', 'toolhint'); attRow.id = 'chat-attachments';\n" +
  "  picker.addEventListener('change', async () => {\n" +
  "    const file = picker.files && picker.files[0];\n" +
  "    if (!file) return;\n" +
  "    attRow.textContent = '上传中…';\n" +
  "    const text = await file.text();\n" +
  "    const r = await api('/api/attachments', { method: 'POST', body: JSON.stringify({ name: file.name, content: text }) });\n" +
  "    if (r.data && r.data.ok) {\n" +
  "      state.paths.push(r.data.data.path);\n" +
  "      attRow.textContent = '附件：' + (r.data.data.name || file.name) + '（共 ' + state.paths.length + ' 个）';\n" +
  "    } else {\n" +
  "      attRow.textContent = '上传失败：' + ((r.data && r.data.error) || r.status);\n" +
  "    }\n" +
  "  });\n" +
  "  comp.appendChild(picker); comp.appendChild(attRow);\n" +
  "}\n"
}
