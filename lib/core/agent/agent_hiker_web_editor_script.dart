/// 网页版海阔规则编辑器 (Web IDE) 内嵌交互逻辑脚本
class AgentHikerWebEditorScript {
  AgentHikerWebEditorScript._();

  static const String jsSource = r'''
const S = {
  rules: [],
  jsTitles: [],
  currentJsName: '',
  currentRule: null,
  currentKind: 'hiker',
  activeField: 'find_rule',
  pages: [],
  dirty: false,
  token: localStorage.getItem('dc_mcp_token') || '',
};

const BASIC_FIELDS = [
  'title','author','version','group','url','col_type','ua','type','titleColor',
  'icon','search_url','detail_col_type','sdetail_col_type',
  'class_name','class_url','area_name','area_url','year_name','year_url','sort_name','sort_url'
];
const SCRIPT_FIELDS = [
  { key: 'find_rule', label: '首页 find_rule' },
  { key: 'preRule', label: '预处理 preRule' },
  { key: 'searchFind', label: '搜索 searchFind' },
  { key: 'detail_find_rule', label: '详情 detail_find_rule' },
  { key: 'sdetail_find_rule', label: '搜索二级 sdetail_find_rule' }
];
const SNIPPETS = [
  ['js:', 'js:\n'],
  ['setResult', 'setResult(d);'],
  ['d.push', "d.push({\n  title: '',\n  pic_url: '',\n  desc: '',\n  url: '',\n  col_type: 'movie_3'\n});"],
  ['pdfa', "pdfa(html, 'list&&item')"],
  ['pdfh', "pdfh(it, 'selector&&Text')"],
  ['pd', "pd(it, 'a&&href')"],
  ['fetch', "fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } })"],
  ['MY_URL', 'MY_URL'],
  ['MY_PAGE', 'MY_PAGE'],
  ['$.require', "$.require('path')"],
  ['log', 'log();']
];

function toast(msg, isErr) {
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.className = 'toast' + (isErr ? ' err' : '');
  setTimeout(() => el.classList.add('hidden'), 2600);
}

function headers(isJson = true) {
  const h = {};
  if (isJson) h['Content-Type'] = 'application/json';
  if (S.token) h['Authorization'] = 'Bearer ' + S.token;
  return h;
}

async function apiJson(url, opts = {}) {
  const res = await fetch(url, { ...opts, headers: { ...headers(Boolean(opts.body)), ...(opts.headers || {}) } });
  if (res.status === 401) {
    document.getElementById('modeBadge').textContent = '需令牌认证 (401)';
    toast('请输入局域网配对令牌后点击「认证」', true);
    throw new Error('HTTP 401 Unauthorized');
  }
  const txt = await res.text();
  try { return JSON.parse(txt); } catch { return txt; }
}

async function invokeTool(tool, args = {}) {
  return apiJson('/api/agent/invoke', {
    method: 'POST',
    body: JSON.stringify({ tool, args, channelMode: 'interactive' })
  });
}

function saveTokenAndReload() {
  S.token = document.getElementById('tokenInput').value.trim();
  localStorage.setItem('dc_mcp_token', S.token);
  bootstrap();
}

function switchTab(name) {
  if (name === 'json' && S.currentKind !== 'deep_app') syncFormToJson();
  if (name === 'js' && !S.jsTitles.length) loadJsTitles();
  document.querySelectorAll('.tab').forEach(b => b.classList.toggle('active', b.dataset.tab === name));
  document.querySelectorAll('.tab-panel').forEach(p => p.classList.toggle('active', p.id === 'tab-' + name));
}

async function bootstrap() {
  try {
    const qp = new URLSearchParams(location.search);
    if (qp.get('token')) {
      S.token = qp.get('token').trim();
      localStorage.setItem('dc_mcp_token', S.token);
      history.replaceState(null, '', location.pathname);
    }
    document.getElementById('tokenInput').value = S.token;

    const [colTypes, rulesRes] = await Promise.all([
      apiJson('/getColTypes'),
      invokeTool('list_rules', { limit: 100 })
    ]);
    if (Array.isArray(colTypes)) {
      document.getElementById('colTypeList').innerHTML = colTypes.map(c => `<option value="${c}">`).join('');
    }
    S.rules = (rulesRes.data && rulesRes.data.rules) || [];
    document.getElementById('modeBadge').textContent = `已连接 (${S.rules.length} 条)`;
    renderRuleList();
    if (!S.currentRule) createEmptyHikerRule();
  } catch (e) {
    document.getElementById('ruleList').innerHTML = `<div class="muted pad">${e.message}</div>`;
  }
}

function renderRuleList() {
  const q = document.getElementById('ruleFilter').value.trim().toLowerCase();
  const list = S.rules.filter(r => !q || (r.title || '').toLowerCase().includes(q));
  const root = document.getElementById('ruleList');
  if (!list.length) {
    root.innerHTML = '<div class="muted pad">暂无匹配规则</div>';
    return;
  }
  root.innerHTML = list.map(r => {
    const isDsl = r.kind === 'deep_app';
    const active = S.currentRule && S.currentRule.title === r.title ? ' active' : '';
    return `<div class="rule-item${active}" onclick='selectRule(${JSON.stringify(r.title)})'>
      <span>${esc(r.title)}</span>
      <span class="tag ${isDsl ? 'dsl' : ''}">${isDsl ? 'DeepApp' : '海阔'}</span>
    </div>`;
  }).join('');
}

function esc(s) {
  return String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
}

function createEmptyHikerRule() {
  loadRuleIntoEditor({
    title: '', author: '', version: 0, group: '默认',
    url: 'hiker://empty', col_type: 'movie_3', ua: 'mobile', type: 'video',
    find_rule: 'js:\nsetResult([]);', pages: []
  }, 'hiker');
  toast('已创建空白海阔规则草稿');
}

async function selectRule(title) {
  const res = await invokeTool('get_rule', { title });
  if (res.status !== 'OK' || !res.data || !res.data.rule) {
    toast(res.message || '加载规则失败', true);
    return;
  }
  loadRuleIntoEditor(res.data.rule, res.data.ruleKind || 'hiker');
  renderRuleList();
}

function loadRuleIntoEditor(ruleObj, kind) {
  S.currentKind = kind;
  S.currentRule = JSON.parse(JSON.stringify(ruleObj));
  document.getElementById('deepAppBanner').classList.toggle('hidden', kind !== 'deep_app');
  if (kind === 'deep_app') {
    document.getElementById('jsonArea').value = JSON.stringify(S.currentRule, null, 2);
    switchTab('json');
    return;
  }
  BASIC_FIELDS.forEach(k => {
    const el = document.getElementById('f_' + k);
    if (el) el.value = ruleObj[k] ?? (k === 'version' ? 0 : '');
  });
  S.pages = Array.isArray(ruleObj.pages) ? ruleObj.pages : [];
  renderScriptSwitchers();
  renderPagesList();
  selectScriptField('find_rule');
  syncFormToJson();
  S.dirty = false;
}

function collectRuleObj() {
  if (S.currentKind === 'deep_app') {
    try { return JSON.parse(document.getElementById('jsonArea').value); } catch { return S.currentRule; }
  }
  const obj = { ...(S.currentRule || {}) };
  BASIC_FIELDS.forEach(k => {
    const el = document.getElementById('f_' + k);
    if (!el) return;
    obj[k] = k === 'version' ? parseInt(el.value || '0', 10) || 0 : el.value;
  });
  obj.pages = S.pages;
  return obj;
}

function renderScriptSwitchers() {
  const items = [
    ...SCRIPT_FIELDS.map(f => ({ key: f.key, label: f.label })),
    ...S.pages.map((p, idx) => ({ key: 'page:' + idx, label: '子页:' + (p.path || p.name || idx) }))
  ];
  document.getElementById('scriptSwitcher').innerHTML = items.map(it =>
    `<button class="chip ${S.activeField === it.key ? 'active' : ''}" onclick="selectScriptField('${it.key}')">${esc(it.label)}</button>`
  ).join('');
  document.getElementById('snippetBar').innerHTML = SNIPPETS.map((s, idx) =>
    `<button class="chip" onclick="insertSnippet(${idx})">${esc(s[0])}</button>`
  ).join('');
}

function selectScriptField(key) {
  S.activeField = key;
  const ed = document.getElementById('codeEditor');
  if (key.startsWith('page:')) {
    const idx = parseInt(key.split(':')[1], 10);
    ed.value = (S.pages[idx] && S.pages[idx].rule) || '';
  } else {
    ed.value = (S.currentRule && S.currentRule[key]) || '';
  }
  renderScriptSwitchers();
}

function onCodeEdited() {
  const val = document.getElementById('codeEditor').value;
  if (S.activeField.startsWith('page:')) {
    const idx = parseInt(S.activeField.split(':')[1], 10);
    if (S.pages[idx]) S.pages[idx].rule = val;
  } else {
    if (!S.currentRule) S.currentRule = {};
    S.currentRule[S.activeField] = val;
  }
  markDirty();
}

function insertSnippet(idx) {
  const code = SNIPPETS[idx][1];
  const ed = document.getElementById('codeEditor');
  const start = ed.selectionStart ?? ed.value.length;
  const end = ed.selectionEnd ?? ed.value.length;
  ed.value = ed.value.slice(0, start) + code + ed.value.slice(end);
  ed.focus();
  onCodeEdited();
}

function renderPagesList() {
  const root = document.getElementById('pagesList');
  if (!S.pages.length) { root.innerHTML = '<div class="muted">暂无子页面</div>'; return; }
  root.innerHTML = S.pages.map((p, i) => `<div class="page-row">
    <input placeholder="名称" value="${esc(p.name)}" oninput="S.pages[${i}].name=this.value;markDirty()" />
    <input placeholder="path*" value="${esc(p.path)}" oninput="S.pages[${i}].path=this.value;renderScriptSwitchers();markDirty()" />
    <input placeholder="url" value="${esc(p.url)}" oninput="S.pages[${i}].url=this.value;markDirty()" />
    <input placeholder="col_type" value="${esc(p.col_type)}" oninput="S.pages[${i}].col_type=this.value;markDirty()" />
    <button class="btn small" onclick="selectScriptField('page:${i}')">编代码</button>
    <button class="btn small ghost" onclick="S.pages.splice(${i},1);renderPagesList();renderScriptSwitchers();markDirty()">删</button>
  </div>`).join('');
}

function addSubPage() {
  S.pages.push({ name: '新子页', path: 'page_' + (S.pages.length + 1), url: 'hiker://page/empty', col_type: '', rule: 'js:\nsetResult([]);' });
  renderPagesList();
  renderScriptSwitchers();
  markDirty();
}

function bumpVersion() {
  const el = document.getElementById('f_version');
  el.value = (parseInt(el.value || '0', 10) || 0) + 1;
  markDirty();
}

function setUa(v) { document.getElementById('f_ua').value = v; markDirty(); }
function markDirty() { S.dirty = true; }
function syncFormToJson() { document.getElementById('jsonArea').value = JSON.stringify(collectRuleObj(), null, 2); }
function formatJsonArea() {
  try {
    const obj = JSON.parse(document.getElementById('jsonArea').value);
    document.getElementById('jsonArea').value = JSON.stringify(obj, null, 2);
  } catch (e) { toast('JSON 无效: ' + e.message, true); }
}
function applyJsonToForm() {
  try {
    const obj = JSON.parse(document.getElementById('jsonArea').value);
    loadRuleIntoEditor(obj, obj.kind === 'DeepApp' ? 'deep_app' : 'hiker');
    toast('已同步 JSON 到编辑器');
  } catch (e) { toast('JSON 解析失败: ' + e.message, true); }
}
function copyJsonArea() {
  navigator.clipboard.writeText(document.getElementById('jsonArea').value);
  toast('已复制 JSON');
}

async function runValidate() {
  const res = await invokeTool('validate_rule', { rule: collectRuleObj() });
  const d = res.data || {};
  const box = document.getElementById('validateBox');
  const errs = (d.errors || []).map(x => '❌ ' + x.field + ': ' + x.message);
  const warns = (d.warnings || []).map(x => '⚠️ ' + x.field + ': ' + x.message);
  if (!errs.length && !warns.length) {
    box.className = 'diag-box';
    box.textContent = '✅ 校验通过，未发现报错或警告';
  } else {
    box.className = 'diag-box' + (errs.length ? ' err' : '');
    box.textContent = [...errs, ...warns].join('\n');
  }
  switchTab('debug');
}

async function runDraftTest() {
  switchTab('debug');
  const rule = collectRuleObj();
  document.getElementById('dbgMeta').textContent = '正在沙箱执行...';
  const entry = document.getElementById('dbgEntry').value;
  const targetVal = document.getElementById('dbgTargetUrl').value.trim();
  const res = await invokeTool('test_rule_draft', {
    rule,
    entry,
    keyword: document.getElementById('dbgKeyword').value,
    targetUrl: entry === 'page' ? undefined : (targetVal || undefined),
    pagePath: entry === 'page' ? targetVal : undefined,
    page: parseInt(document.getElementById('dbgPage').value || '1', 10) || 1
  });
  const d = res.data || {};
  document.getElementById('dbgMeta').textContent = `(${d.durationMs ?? 0}ms · ${d.itemCount ?? 0} 项)`;
  document.getElementById('dbgItems').textContent = d.error ? ('错误: ' + d.error) : JSON.stringify(d.items ?? d.data ?? d, null, 2);
  document.getElementById('dbgLogs').textContent = Array.isArray(d.logs) ? d.logs.join('\n') : '';
}

async function fetchLogsOnly() {
  const rule = collectRuleObj();
  const res = await invokeTool('get_rule_debug_logs', { ruleTitle: rule.title || undefined, limit: 60 });
  const logs = (res.data && res.data.logs) || [];
  document.getElementById('dbgLogs').textContent = logs.map(l => l.formatted).join('\n') || '暂无日志';
}

async function saveCurrentRule() {
  if (S.currentKind === 'deep_app') {
    toast('DeepApp 请前往桌面端 DeepCloud /dsl-studio 编辑保存', true);
    return;
  }
  const obj = collectRuleObj();
  const res = await apiJson('/saveRule', { method: 'POST', body: JSON.stringify(obj) });
  if (res.isSuccess) {
    S.dirty = false;
    toast(`已保存规则「${res.title}」`);
    await bootstrap();
  } else {
    toast(res.errorMsg || '保存失败', true);
  }
}

async function previewCurrentDeepApp() {
  const obj = collectRuleObj();
  const res = await invokeTool('preview_deep_app', { rule: obj });
  if (res.status === 'OK') toast('已推送到客户端真机热预览页');
  else toast(res.message || '预览失败', true);
}

async function openGuideModal() {
  document.getElementById('guideModal').showModal();
  const res = await invokeTool('list_host_capabilities', { category: 'all' });
  S.guideCatalog = res.data || {};
  S.guideCategory = S.guideCategory || 'all';
  renderGuideCards();
}

function setGuideCategory(cat, btn) {
  S.guideCategory = cat;
  document.querySelectorAll('[data-gcat]').forEach(b => b.classList.toggle('active', b === btn));
  renderGuideCards();
}

function renderGuideCards() {
  const root = document.getElementById('guideCards');
  const data = S.guideCatalog || {};
  const cat = S.guideCategory || 'all';
  const q = (document.getElementById('guideFilterInput')?.value || '').trim().toLowerCase();
  const entries = [];
  if (cat === 'all' || cat === 'ui') (data.uiBlocks || []).forEach(x => entries.push({ badge: 'UI积木', ...x }));
  if (cat === 'all' || cat === 'hiker_api') (data.hikerHostApis || []).forEach(x => entries.push({ badge: '海阔API', ...x }));
  if (cat === 'all' || cat === 'dsl_primitive') (data.dslPrimitives || []).forEach(x => entries.push({ badge: 'DSL原语', ...x }));
  if (cat === 'all' || cat === 'role_provider') {
    (data.installedRoleProviders || []).forEach(x => entries.push({
      badge: x.role || '服务',
      title: `${x.providerId}.${x.pipeline}`,
      summary: x.description || '',
      snippet: JSON.stringify({ op: 'callRole', role: x.role, pipeline: x.pipeline, mode: 'first-success' }, null, 2),
    }));
  }
  const filtered = entries.filter(e => !q || `${e.title || ''} ${e.summary || ''} ${e.badge || ''}`.toLowerCase().includes(q));
  if (!filtered.length) { root.innerHTML = '<div class="muted pad">暂无匹配的能力或组件条目</div>'; return; }
  S.guideSnippets = filtered.map(e => e.snippet || '');
  root.innerHTML = filtered.map((e, i) => `
    <div class="guide-card">
      <div class="guide-card-head">
        <div><strong>${esc(e.title)}</strong> <span class="tag">${esc(e.badge)}</span></div>
        <div class="inline-row">
          <button class="btn small primary" onclick="insertGuideSnippet(${i})">插入代码</button>
          <button class="btn small ghost" onclick="copyGuideSnippet(${i})">复制</button>
        </div>
      </div>
      <div class="muted">${esc(e.summary)}</div>
      <pre>${esc(e.snippet)}</pre>
    </div>`).join('');
}

function insertGuideSnippet(idx) {
  const snip = (S.guideSnippets || [])[idx] || '';
  if (!snip) return;
  const activeTab = document.querySelector('.tab.active')?.dataset?.tab || 'script';
  const targetId = activeTab === 'json' ? 'jsonArea' : (activeTab === 'js' ? 'jsCodeEditor' : 'codeEditor');
  const el = document.getElementById(targetId);
  if (!el) return;
  const start = el.selectionStart || 0;
  el.value = el.value.slice(0, start) + snip + el.value.slice(el.selectionEnd || start);
  if (targetId === 'codeEditor') onCodeEdited();
  document.getElementById('guideModal').close();
  toast('已插入选中片段到当前编辑器');
}

function copyGuideSnippet(idx) {
  const snip = (S.guideSnippets || [])[idx] || '';
  if (!snip) return;
  navigator.clipboard?.writeText(snip);
  toast('已复制到剪贴板');
}

async function refreshClientRules() {
  const res = await apiJson('/refreshRules', { method: 'POST' });
  if (res && res.isSuccess) {
    toast('已通知客户端刷新规则与文件缓存');
    await bootstrap();
  } else {
    toast('刷新请求失败', true);
  }
}

async function loadJsTitles() {
  try {
    const list = await apiJson('/getAllJsTitles');
    S.jsTitles = Array.isArray(list) ? list : [];
    renderJsFileList();
  } catch (e) {
    toast('加载 JS 插件列表失败: ' + e.message, true);
  }
}

function renderJsFileList() {
  const q = (document.getElementById('jsFilter').value || '').trim().toLowerCase();
  const root = document.getElementById('jsFileList');
  const items = S.jsTitles.filter(n => n.toLowerCase().includes(q));
  if (!items.length) {
    root.innerHTML = '<div class="muted pad">暂无匹配的 .js 插件</div>';
    return;
  }
  root.innerHTML = items.map(n => `<div class="rule-item ${S.currentJsName === n ? 'active' : ''}" onclick="selectJsFile(${JSON.stringify(n)})"><span>${esc(n)}</span><span class="tag">.js</span></div>`).join('');
}

async function selectJsFile(name) {
  const txt = await apiJson('/getJsContent?name=' + encodeURIComponent(name));
  S.currentJsName = name;
  document.getElementById('jsFileName').value = name;
  document.getElementById('jsCurrentLabel').textContent = name;
  document.getElementById('jsCodeEditor').value = typeof txt === 'string' ? txt : JSON.stringify(txt, null, 2);
  renderJsFileList();
}

function createEmptyJsFile() {
  S.currentJsName = '';
  document.getElementById('jsFileName').value = 'plugin_' + (S.jsTitles.length + 1) + '.js';
  document.getElementById('jsCurrentLabel').textContent = '(未保存新文件)';
  document.getElementById('jsCodeEditor').value = '// 可在规则中通过 $.require(...) 引入\nexports.init = function () {\n  return {};\n};\n';
  renderJsFileList();
}

async function saveCurrentJsFile() {
  const name = document.getElementById('jsFileName').value.trim();
  const content = document.getElementById('jsCodeEditor').value;
  if (!name) { toast('请输入 JS 插件文件名', true); return; }
  const res = await apiJson('/saveJs', { method: 'POST', body: JSON.stringify({ name, content }) });
  if (res && res.isSuccess) {
    S.currentJsName = res.name || name;
    document.getElementById('jsFileName').value = S.currentJsName;
    document.getElementById('jsCurrentLabel').textContent = S.currentJsName;
    toast('已保存 JS 插件: ' + S.currentJsName);
    await loadJsTitles();
  } else {
    toast((res && res.errorMsg) || '保存 JS 失败', true);
  }
}

window.addEventListener('keydown', e => {
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') { e.preventDefault(); saveCurrentRule(); }
});
bootstrap();
''';
}
