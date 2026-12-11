/// 网页版规则编辑器 (Web IDE) 墨海 DeepPage DSL (v1/v2/v3) 扩展脚本
class AgentDslWebEditorScript {
  AgentDslWebEditorScript._();

  static const String jsSource = r'''
const DSL_SNIPPETS = [
  { ver: 'all', label: 'http 步骤', code: '{\n  "op": "http",\n  "method": "GET",\n  "url": "https://example.com/api?pg=${state.page}"\n}' },
  { ver: 'all', label: 'jsonExtract', code: '{\n  "op": "jsonExtract",\n  "root": "$.list[*]",\n  "fields": { "id": "id", "title": "title | trim", "cover": "pic | resolveUrl" }\n}' },
  { ver: 'all', label: 'htmlExtract', code: '{\n  "op": "htmlExtract",\n  "list": "a",\n  "fields": { "id": "a@href", "title": "a@text | trim", "url": "a@href | resolveUrl" }\n}' },
  { ver: 'all', label: 'fetchPipeline', code: '{ "type": "fetchPipeline", "pipeline": "homeList", "assignTo": "state.items" }' },
  { ver: 'all', label: 'navigate', code: '{ "type": "navigate", "page": "detail", "params": { "id": "${item.id}", "title": "${item.title}" } }' },
  { ver: 'all', label: 'setState', code: '{ "type": "setState", "patch": { "page": 1 } }' },
  { ver: 'v2', label: 'setAppState (v2)', code: '{ "type": "setAppState", "patch": { "refreshedAt": "now" } }' },
  { ver: 'v2', label: 'navigateBack (v2)', code: '{ "type": "navigateBack", "delta": 1, "result": { "lastId": "${route.id}" } }' },
  { ver: 'v2', label: 'parallel (v2)', code: '{ "type": "parallel", "actions": [] }' },
  { ver: 'v2', label: 'pagination (v2)', code: '"pagination": { "pipeline": "homeList", "assignTo": "state.items", "mode": "page", "paramKey": "page" }' },
  { ver: 'v3', label: 'TopTabs (v3)', code: '{\n  "id": "tabs",\n  "type": "TopTabs",\n  "props": { "activeValue": "${state.tab}", "items": [{ "key": "main", "label": "首页" }] },\n  "children": []\n}' },
  { ver: 'v3', label: 'BottomNav (v3)', code: '{\n  "id": "bnav",\n  "type": "BottomNav",\n  "props": { "activeValue": "${state.tab}", "items": [{ "key": "home", "label": "主页", "icon": "home" }] },\n  "children": []\n}' },
  { ver: 'v3', label: 'Repeat (v3)', code: '{\n  "id": "rep",\n  "type": "Repeat",\n  "bind": "${state.records}",\n  "itemTemplate": { "id": "row", "type": "Text", "props": { "text": "${item.title}" } }\n}' },
  { ver: 'v3', label: 'If 条件分支 (v3)', code: '{\n  "id": "cond",\n  "type": "If",\n  "props": { "test": "${state.ready}" },\n  "thenChild": { "id": "ok_txt", "type": "Text", "props": { "text": "已就绪" } },\n  "elseChild": { "id": "wait_txt", "type": "Text", "props": { "text": "加载中" } }\n}' },
  { ver: 'v3', label: 'WebEmbed (v3)', code: '{\n  "id": "web",\n  "type": "WebEmbed",\n  "props": { "url": "https://example.invalid" }\n}' },
  { ver: 'v3', label: 'mapFields (v3)', code: '{\n  "op": "mapFields",\n  "fields": { "id": "${item.id}", "title": "${item.name}" }\n}' }
];

function detectDslVersion(obj) {
  if (obj && obj.dslContract === 'v3') return 'v3';
  return obj && obj.dslContract === 'v2' ? 'v2' : 'v1';
}

function onDeepAppLoaded(ruleObj, kind) {
  const bar = document.getElementById('dslSnippetBar');
  const badge = document.getElementById('dslVerBadge');
  if (!bar) return;
  if (kind !== 'deep_app') {
    bar.innerHTML = '';
    bar.classList.add('hidden');
    return;
  }
  const ver = detectDslVersion(ruleObj);
  if (badge) badge.textContent = ver === 'v3' ? 'v3 (自由编排)' : ver === 'v2' ? 'v2 (强契约)' : 'v1 (兼容)';
  bar.classList.remove('hidden');
  renderDslSnippetBar(ver);
}

function renderDslSnippetBar(ver) {
  const bar = document.getElementById('dslSnippetBar');
  if (!bar) return;
  const visible = DSL_SNIPPETS.filter(s => s.ver === 'all' || s.ver === ver || (ver === 'v3' && s.ver === 'v2'));
  bar.innerHTML = visible.map((s) => {
    const idx = DSL_SNIPPETS.indexOf(s);
    return `<button class="chip" onclick="insertDslSnippet(${idx})">${esc(s.label)}</button>`;
  }).join('');
}

function insertDslSnippet(idx) {
  const item = DSL_SNIPPETS[idx];
  const area = document.getElementById('jsonArea');
  if (!item || !area) return;
  const start = area.selectionStart ?? area.value.length;
  const end = area.selectionEnd ?? area.value.length;
  area.value = area.value.slice(0, start) + item.code + area.value.slice(end);
  area.focus();
  markDirty();
}

function openDslGenModal() {
  const dlg = document.getElementById('dslGenModal');
  if (dlg) dlg.showModal();
}

async function generateDslViaMcp() {
  const version = document.getElementById('genDslVersion').value;
  const mode = document.getElementById('genDslMode').value;
  const title = document.getElementById('genDslTitle').value.trim() || '新采集微应用';
  const url = document.getElementById('genDslUrl').value.trim() || 'https://example.com/api/list?page=${state.page}';
  const listPath = document.getElementById('genDslListPath').value.trim() || 'list';
  const styleRecipe = document.getElementById('genDslRecipe').value;

  const res = await invokeTool('generate_deep_app', {
    version,
    mode,
    title,
    url,
    listPath,
    styleRecipe
  });
  if (res.status !== 'OK' || !res.data || !res.data.rule) {
    toast(res.message || 'MCP 生成 DeepApp 失败', true);
    return;
  }
  const dlg = document.getElementById('dslGenModal');
  if (dlg) dlg.close();
  resetAuthoringBaseline();
  loadRuleIntoEditor(res.data.rule, 'deep_app');
  toast(`已按 DSL ${version} 生成「${title}」`);
}
''';
}
