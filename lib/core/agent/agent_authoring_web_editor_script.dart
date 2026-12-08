/// Web IDE 使用与外部 MCP 一致的基线、回执和分层结果。
class AgentAuthoringWebEditorScript {
  static const String jsSource = r'''
function makeAuthoringId() { return globalThis.crypto?.randomUUID?.() || ('request-' + Date.now() + '-' + Math.random().toString(16).slice(2)); }
function resetAuthoringBaseline() { S.authoringBase = null; S.saveAttempt = null; S.lastRunId = null; S.lastPreviewId = null; S.documentEpoch = (S.documentEpoch || 0) + 1; }
function setAuthoringBaseline(data) { S.authoringBase = { id: data.targetRuleId || data.id, hash: data.committedContentHash || data.contentHash }; }
function authoringMessage(data) {
  if (data.preview) return ({ published: '预览已发布，等待宿主接收', received: '宿主已接收，等待渲染', rendered: '该版本已渲染（不代表媒体解码）', failed: '预览失败', superseded: '该预览已被新版替代' })[data.preview.phase] || '预览状态未知';
  if (data.committed) return data.readback === 'passed' ? '已保存并回读一致；运行验证范围请查看报告' : '已保存，回读尚未确认；请查询原回执';
  if (data.verification?.status === 'passed') return '本次声明的用例与断言通过，其他入口未覆盖';
  if (data.stages?.execution?.status === 'passed') return '入口执行完成，业务验证尚未完成';
  return '尚未完成验证';
}
function authoringError(res) { return res.errorCode === 'CONTENT_CONFLICT' || res.errorCode === 'PRECONDITION_REQUIRED' ? '客户端规则已变化或缺少编辑基线；当前草稿保留，请重新读取后合并' : (res.message || '调用失败'); }
async function runValidate() {
  switchTab('debug');
  try {
    const res = await invokeTool('validate_rule', { rule: collectRuleObj() });
    const d = res.data || {}, box = document.getElementById('validateBox');
    const issues = d.diagnostics || [...(d.errors || []), ...(d.warnings || [])];
    box.className = 'diag-box' + (res.status !== 'OK' || d.valid !== true ? ' err' : '');
    box.textContent = res.status !== 'OK' ? authoringError(res) : d.valid === true && !issues.length ? '静态校验通过；尚未运行' : issues.map(x => `${x.code || x.severity} ${x.path || x.field}: ${x.message}`).join(String.fromCharCode(10));
  } catch (e) { toast('校验结果未知：' + e.message, true); }
}
async function runDraftTest() {
  switchTab('debug');
  const requestId = makeAuthoringId(); S.lastPreviewId = null; S.lastRunId = null; S.lastRunRequestId = requestId;
  const epoch = S.documentEpoch || 0, version = S.editVersion || 0;
  const entry = document.getElementById('dbgEntry').value, target = document.getElementById('dbgTargetUrl').value.trim();
  document.getElementById('dbgMeta').textContent = '正在执行当前入口...';
  try {
    const res = await invokeTool('test_rule_draft', { rule: collectRuleObj(), requestId, totalTimeoutMs: 60000, entry,
      keyword: document.getElementById('dbgKeyword').value, targetUrl: entry === 'page' ? undefined : target || undefined,
      pagePath: entry === 'page' ? target : undefined, page: parseInt(document.getElementById('dbgPage').value || '1', 10) || 1 });
    if (epoch !== (S.documentEpoch || 0) || S.lastRunRequestId !== requestId) return;
    if (version !== (S.editVersion || 0)) { document.getElementById('dbgMeta').textContent = '草稿已修改，旧结果不认证当前内容'; return; }
    const d = res.data || {}; S.lastRunId = d.runId;
    document.getElementById('dbgMeta').textContent = res.status === 'OK' ? authoringMessage(d) : authoringError(res);
    document.getElementById('dbgItems').textContent = JSON.stringify(d, null, 2);
    document.getElementById('dbgLogs').textContent = (d.logs || []).map(l => typeof l === 'string' ? l : l.message).join(String.fromCharCode(10));
  } catch (e) { document.getElementById('dbgMeta').textContent = '结果未知；可查询本次运行回执，不自动重跑'; }
}
async function fetchLogsOnly() {
  const id = S.lastPreviewId || S.lastRunId, requestId = id ? undefined : S.lastRunRequestId;
  const res = await invokeTool('get_rule_debug_logs', id ? { runId: id, limit: 60 } : requestId ? { requestId, limit: 60 } : { ruleTitle: collectRuleObj().title, limit: 60 });
  const d = res.data || {};
  document.getElementById('dbgLogs').textContent = (d.logs || []).map(l => l.formatted || l.message).join(String.fromCharCode(10)) || '暂无本次日志';
  if (d.report) document.getElementById('dbgMeta').textContent = authoringMessage(d.report);
  else if (d.state) document.getElementById('dbgMeta').textContent = '运行回执：' + d.state;
}
async function saveCurrentRule() {
  const rule = collectRuleObj(), base = S.authoringBase;
  const payload = { rule, intent: base?.id ? 'update' : 'create', ...(base?.id ? { targetRuleId: base.id, expectedContentHash: base.hash } : {}) };
  const serialized = JSON.stringify(payload);
  if (!S.saveAttempt || S.saveAttempt.payload !== serialized) S.saveAttempt = { payload: serialized, key: makeAuthoringId() };
  const key = S.saveAttempt.key, epoch = S.documentEpoch || 0, version = S.editVersion || 0;
  try {
    const res = await invokeTool('save_rule', { ...payload, idempotencyKey: key });
    if (res.status !== 'OK' || !res.data?.committed) { toast(authoringError(res), true); return; }
    if (epoch !== (S.documentEpoch || 0)) return;
    const d = res.data; setAuthoringBaseline(d); S.saveAttempt = null;
    if (version === (S.editVersion || 0)) { loadRuleIntoEditor(d.normalizedRule, d.ruleKind); S.dirty = false; }
    toast(authoringMessage(d), d.readback !== 'passed');
    document.getElementById('dbgItems').textContent = JSON.stringify(d, null, 2);
    await bootstrap();
  } catch (e) { toast('保存结果未知；保留草稿与请求标识，请先查询保存回执', true); }
}
async function querySaveReceipt() {
  if (!S.saveAttempt) { toast('没有待确认的保存请求'); return; }
  const res = await invokeTool('save_rule', { receiptOnly: true, idempotencyKey: S.saveAttempt.key });
  document.getElementById('dbgItems').textContent = JSON.stringify(res.data || res, null, 2); switchTab('debug');
  const d = res.data?.receipt;
  if (d?.committed) toast('已确认原请求保存成功；草稿保留，请回读后合并');
}
async function applyLocalPatch(ops) {
  const rule = collectRuleObj();
  const checked = await invokeTool('validate_rule', { rule });
  if (checked.status !== 'OK' || !checked.data?.contentHash) throw new Error(authoringError(checked));
  const res = await invokeTool('patch_rule_draft', { rule, baseContentHash: checked.data.contentHash, ops });
  if (res.status !== 'OK') { toast(authoringError(res), true); return; }
  loadRuleIntoEditor(res.data.rule, S.currentKind); markDirty();
  document.getElementById('dbgItems').textContent = JSON.stringify({ changedPaths: res.data.changedPaths, diagnostics: res.data.diagnostics }, null, 2); switchTab('debug');
}
async function openLocalPatch() {
  const input = prompt('输入 JSON Pointer 补丁数组（仅修改内存草稿）', '[{"op":"replace","path":"/title","value":"新名称"}]');
  if (!input) return;
  try { await applyLocalPatch(JSON.parse(input)); } catch (e) { toast('补丁失败：' + e.message, true); }
}
async function previewCurrentDeepApp() {
  const res = await invokeTool(S.currentKind === 'deep_app' ? 'preview_deep_app' : 'preview_rule_draft', { rule: collectRuleObj(), requestId: makeAuthoringId() });
  if (res.status === 'OK') { S.lastPreviewId = res.data?.runId; toast(authoringMessage(res.data || {})); }
  else toast(authoringError(res), true);
}
''';
}
