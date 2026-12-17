import 'agent_authoring_web_editor_script.dart';
import 'agent_dsl_web_editor_script.dart';
import 'agent_hiker_web_editor_script.dart';

/// 离线自包含海阔规则网页编辑器 (Web IDE) HTML 壳生成器
///
/// 严格安全模型：静态 HTML 不含任何规则列表、密钥或个人数据；
/// 全部读写/校验/试跑/保存均在浏览器初始化后通过认证 API 获取。
class AgentHikerWebEditorHtml {
  AgentHikerWebEditorHtml._();

  static String renderPage() {
    return '''<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>双轨规则 Web IDE (扩展规则 + DeepPage DSL) · DeepCloud</title>
<style>
${_css()}
</style>
</head>
<body>
<div class="app">
  <header class="topbar">
    <div class="brand">
      <span class="dot"></span>
      <strong>双轨规则 Web IDE</strong>
      <span class="badge" id="modeBadge">就绪</span>
    </div>
    <div class="token-box">
      <input id="tokenInput" type="password" placeholder="局域网配对令牌 (Bearer Token)" autocomplete="off" />
      <button class="btn ghost" onclick="saveTokenAndReload()">认证</button>
    </div>
    <div class="top-actions">
      <button class="btn" onclick="openGuideModal()">开发手册</button>
      <button class="btn" onclick="refreshClientRules()">刷新客户端</button>
      <button class="btn" onclick="runValidate()">校验</button>
      <button class="btn accent" onclick="runDraftTest()">试跑预览</button>
      <button class="btn primary" onclick="saveCurrentRule()">保存 (Ctrl+S)</button>
<button class="btn" onclick="querySaveReceipt()">查询保存回执</button>
<button class="btn" onclick="openLocalPatch()">局部修订</button>
    </div>
  </header>

  <div class="workspace">
    <aside class="sidebar">
      <div class="sidebar-head">
        <input id="ruleFilter" placeholder="搜索规则标题..." oninput="renderRuleList()" />
        <button class="btn small" onclick="createEmptyHikerRule()">+ 扩展</button>
        <button class="btn primary small" onclick="openDslGenModal()">+ MCP DSL</button>
      </div>
      <div class="rule-list" id="ruleList">
        <div class="muted pad">正在加载规则列表...</div>
      </div>
    </aside>

    <main class="main-pane">
      <div id="deepAppBanner" class="banner hidden">
        <div>
          <strong>墨海原生规则（DeepPage DSL <span id="dslVerBadge">v1</span>）</strong>
          <div class="muted">支持直接编辑 JSON、按版本插入 DSL 片段、校验、试跑与推真机热预览；可视化编排可前往 <code>DeepCloud /dsl-studio</code>。</div>
        </div>
        <div class="banner-actions">
          <button class="btn small" onclick="openDslGenModal()">MCP 重生成</button>
          <button class="btn accent small" onclick="previewCurrentDeepApp()">推到真机热预览</button>
        </div>
      </div>

      <nav class="tabs" id="editorTabs">
        <button class="tab active" data-tab="basic" onclick="switchTab('basic')">基础配置</button>
        <button class="tab" data-tab="script" onclick="switchTab('script')">脚本与子页面</button>
        <button class="tab" data-tab="json" onclick="switchTab('json')">JSON 源码</button>
        <button class="tab" data-tab="debug" onclick="switchTab('debug')">试跑与日志</button>
        <button class="tab" data-tab="js" onclick="switchTab('js')">JS 插件文件</button>
      </nav>

      <section id="tab-basic" class="tab-panel active">
        <div class="grid2">
          <label>规则标题 (title) *<input id="f_title" oninput="markDirty()" /></label>
          <label>作者 (author)<input id="f_author" oninput="markDirty()" /></label>
          <label>版本号 (version)
            <div class="inline-row">
              <input id="f_version" type="number" oninput="markDirty()" />
              <button class="btn small" onclick="bumpVersion()">+1</button>
            </div>
          </label>
          <label>分组 (group)<input id="f_group" oninput="markDirty()" /></label>
          <label class="span2">首页链接 (url) *<input id="f_url" placeholder="https://... 或 hiker://empty" oninput="markDirty()" /></label>
          <label>显示样式 (col_type)
            <input id="f_col_type" list="colTypeList" oninput="markDirty()" />
            <datalist id="colTypeList"></datalist>
          </label>
          <label>UA 标识 (ua)
            <div class="inline-row">
              <input id="f_ua" oninput="markDirty()" />
              <button class="btn small ghost" onclick="setUa('mobile')">mobile</button>
              <button class="btn small ghost" onclick="setUa('pc')">pc</button>
            </div>
          </label>
          <label>分类属性 (type)<input id="f_type" placeholder="video / novel / comic" oninput="markDirty()" /></label>
          <label>标题色 (titleColor)<input id="f_titleColor" placeholder="#ff4f52" oninput="markDirty()" /></label>
          <label class="span2">图标链接 (icon)<input id="f_icon" oninput="markDirty()" /></label>
          <label class="span2">搜索链接 (search_url)<input id="f_search_url" placeholder="https://.../search?wd=**&pg=fypage" oninput="markDirty()" /></label>
          <label>二级样式 (detail_col_type)<input id="f_detail_col_type" list="colTypeList" oninput="markDirty()" /></label>
          <label>搜索二级样式 (sdetail_col_type)<input id="f_sdetail_col_type" list="colTypeList" oninput="markDirty()" /></label>
          <label>一级分类名 (class_name)<input id="f_class_name" oninput="markDirty()" /></label>
          <label>一级分类值 (class_url)<input id="f_class_url" oninput="markDirty()" /></label>
          <label>地区名 (area_name)<input id="f_area_name" oninput="markDirty()" /></label>
          <label>地区值 (area_url)<input id="f_area_url" oninput="markDirty()" /></label>
          <label>年份名 (year_name)<input id="f_year_name" oninput="markDirty()" /></label>
          <label>年份值 (year_url)<input id="f_year_url" oninput="markDirty()" /></label>
          <label>排序名 (sort_name)<input id="f_sort_name" oninput="markDirty()" /></label>
          <label>排序值 (sort_url)<input id="f_sort_url" oninput="markDirty()" /></label>
        </div>
      </section>

      <section id="tab-script" class="tab-panel">
        <div class="script-switcher" id="scriptSwitcher"></div>
        <div class="snippet-bar" id="snippetBar"></div>
        <textarea id="codeEditor" class="code-area" spellcheck="false" oninput="onCodeEdited()"></textarea>
        <div class="pages-box">
          <div class="pages-head">
            <strong>子页面列表 (pages)</strong>
            <button class="btn small" onclick="addSubPage()">+ 新增子页面</button>
          </div>
          <div id="pagesList"></div>
        </div>
      </section>

      <section id="tab-json" class="tab-panel">
        <div class="inline-row pad-bottom">
          <button class="btn small" onclick="syncFormToJson()">从表单刷新</button>
          <button class="btn small" onclick="formatJsonArea()">格式化</button>
          <button class="btn small primary" onclick="applyJsonToForm()">应用 JSON 到表单</button>
          <button class="btn small ghost" onclick="copyJsonArea()">复制 JSON</button>
        </div>
        <div class="snippet-bar hidden" id="dslSnippetBar"></div>
        <textarea id="jsonArea" class="code-area tall" spellcheck="false" oninput="markDirty()"></textarea>
      </section>

      <section id="tab-debug" class="tab-panel">
        <div class="debug-controls">
          <select id="dbgEntry">
            <option value="home">首页 home</option>
            <option value="search">搜索 search</option>
            <option value="detail">详情 detail</option>
            <option value="page">子页面 page</option>
          </select>
          <input id="dbgKeyword" placeholder="keyword（搜索用）" value="测试" />
          <input id="dbgTargetUrl" placeholder="可选：覆盖测试 URL / pagePath" />
          <input id="dbgPage" type="number" value="1" style="width:76px" />
          <button class="btn accent" onclick="runDraftTest()">立即试跑</button>
          <button class="btn ghost" onclick="fetchLogsOnly()">刷新台账日志</button>
        </div>
        <div id="validateBox" class="diag-box hidden"></div>
        <div class="debug-split">
          <div class="debug-col">
            <div class="col-title">试跑解析条目 <span id="dbgMeta" class="muted"></span></div>
            <pre id="dbgItems" class="out-pre">点击「立即试跑」执行沙箱测试（不会写入数据库）。</pre>
          </div>
          <div class="debug-col">
            <div class="col-title">HikerDebugConsole 实时日志</div>
            <pre id="dbgLogs" class="out-pre"></pre>
          </div>
        </div>
      </section>

      <section id="tab-js" class="tab-panel">
        <div class="debug-controls">
          <input id="jsFilter" placeholder="筛选 .js 插件..." oninput="renderJsFileList()" />
          <input id="jsFileName" placeholder="插件文件名，如 common.js" style="min-width:210px" />
          <button class="btn small" onclick="createEmptyJsFile()">+ 新建 JS</button>
          <button class="btn small ghost" onclick="loadJsTitles()">刷新列表</button>
          <button class="btn small primary" onclick="saveCurrentJsFile()">保存 JS 文件</button>
        </div>
        <div class="debug-split">
          <div class="debug-col">
            <div class="col-title">hiker://files/ 插件列表</div>
            <div id="jsFileList" class="rule-list"><div class="muted pad">点击刷新或切换到此页签加载 .js 文件</div></div>
          </div>
          <div class="debug-col">
            <div class="col-title">JS 插件源码 <span id="jsCurrentLabel" class="muted"></span></div>
            <textarea id="jsCodeEditor" class="code-area tall" spellcheck="false" placeholder="// 通过 \$.require('文件名.js') 在规则中复用"></textarea>
          </div>
        </div>
      </section>
    </main>
  </div>
</div>

<dialog id="guideModal" class="guide-dialog">
  <div class="guide-head">
    <strong>墨海能力字典与通用组件积木（MCP 同源）</strong>
    <button class="btn small ghost" onclick="document.getElementById('guideModal').close()">关闭</button>
  </div>
  <div class="debug-controls" style="margin-bottom:8px">
    <button class="chip active" data-gcat="all" onclick="setGuideCategory('all',this)">全部</button>
    <button class="chip" data-gcat="ui" onclick="setGuideCategory('ui',this)">通用组件积木</button>
    <button class="chip" data-gcat="hiker_api" onclick="setGuideCategory('hiker_api',this)">扩展宿主函数</button>
    <button class="chip" data-gcat="dsl_primitive" onclick="setGuideCategory('dsl_primitive',this)">DeepPage 原语</button>
    <button class="chip" data-gcat="role_provider" onclick="setGuideCategory('role_provider',this)">已装服务</button>
    <input id="guideFilterInput" placeholder="搜索组件或函数..." oninput="renderGuideCards()" style="flex:1;min-width:150px" />
  </div>
  <div id="guideCards" class="guide-cards"><div class="muted pad">正在加载能力字典...</div></div>
</dialog>

<dialog id="dslGenModal" class="guide-dialog" style="width:min(540px,94vw)">
  <div class="guide-head">
    <strong>MCP 版本化生成 DeepPage DSL 规则</strong>
    <button class="btn small ghost" onclick="document.getElementById('dslGenModal').close()">关闭</button>
  </div>
  <div class="grid2" style="margin-bottom:12px">
    <label>DSL 协议版本
      <select id="genDslVersion">
        <option value="v3" selected>v3（自由布局 / 声明式六算子 / WebEmbed）</option>
        <option value="v2">v2（强契约多页 / pagination / appState）</option>
        <option value="v1">v1（经典兼容版）</option>
      </select>
    </label>
    <label>骨架模式
      <select id="genDslMode">
        <option value="json" selected>JSON 接口提取</option>
        <option value="html">HTML 网页提取</option>
        <option value="bento">Bento 桌面看板</option>
        <option value="top-tabs">v3 顶部页签 (TopTabs)</option>
        <option value="bottom-nav">v3 底部导航 (BottomNav)</option>
        <option value="blank-workbench">v3 自由工作台 (Workbench)</option>
        <option value="blank">空白白盒骨架</option>
      </select>
    </label>
    <label>应用名称<input id="genDslTitle" value="新采集微应用" /></label>
    <label>风格配方
      <select id="genDslRecipe">
        <option value="editorial" selected>editorial</option>
        <option value="cinema">cinema</option>
        <option value="bento">bento</option>
        <option value="glass-minimal">glass-minimal</option>
        <option value="compact-geek">compact-geek</option>
        <option value="gallery">gallery</option>
      </select>
    </label>
    <label class="span2">目标网址 / API<input id="genDslUrl" value="https://example.com/api/list?page=\${state.page}" /></label>
    <label class="span2">JSON 列表路径<input id="genDslListPath" value="list" /></label>
  </div>
  <div class="inline-row" style="justify-content:flex-end">
    <button class="btn ghost" onclick="document.getElementById('dslGenModal').close()">取消</button>
    <button class="btn primary" onclick="generateDslViaMcp()">MCP 生成并载入编辑器</button>
  </div>
</dialog>

<div id="toast" class="toast hidden"></div>
<script>
${AgentHikerWebEditorScript.jsSource}
${AgentDslWebEditorScript.jsSource}
${AgentAuthoringWebEditorScript.jsSource}
</script>
</body>
</html>''';
  }

  static String _css() => r'''
*{box-sizing:border-box}
body{margin:0;background:#181a1f;color:#d4d7de;font:13px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,monospace}
.app{display:flex;flex-direction:column;height:100vh}
.topbar{display:flex;flex-wrap:wrap;gap:10px;align-items:center;padding:8px 14px;background:#21242b;border-bottom:1px solid #303440}
.brand{display:flex;align-items:center;gap:8px;margin-right:auto}
.dot{width:9px;height:9px;border-radius:50%;background:#3fb950}
.badge{padding:2px 8px;border-radius:99px;background:#2d333f;font-size:11px;color:#8ec0ff}
.token-box{display:flex;gap:6px;align-items:center}
.token-box input,input,select,textarea{background:#121418;color:#e6e8ed;border:1px solid #343946;border-radius:6px;padding:6px 8px;font-size:12.5px}
.top-actions{display:flex;gap:6px;flex-wrap:wrap}
.btn{background:#2d323e;color:#e6e8ed;border:1px solid #3c4252;border-radius:6px;padding:6px 11px;cursor:pointer;font-size:12px}
.btn:hover{filter:brightness(1.15)}
.btn.primary{background:#2f6feb;border-color:#388bfd;color:#fff}
.btn.accent{background:#238636;border-color:#2ea043;color:#fff}
.btn.ghost{background:transparent}
.btn.small{padding:4px 8px;font-size:11.5px}
.workspace{display:flex;flex:1;min-height:0}
.sidebar{width:240px;min-width:200px;background:#1c1f26;border-right:1px solid #303440;display:flex;flex-direction:column}
.sidebar-head{padding:10px;display:flex;flex-direction:column;gap:6px;border-bottom:1px solid #2b2f3a}
.rule-list{flex:1;overflow:auto;padding:6px}
.rule-item{display:flex;align-items:center;justify-content:space-between;gap:6px;padding:7px 9px;border-radius:6px;cursor:pointer;margin-bottom:3px}
.rule-item:hover{background:#272b35}
.rule-item.active{background:#293855;color:#fff}
.tag{font-size:10px;padding:1px 5px;border-radius:4px;background:#2d333f;color:#9da5b4}
.tag.dsl{background:#3c2a54;color:#d2a8ff}
.main-pane{flex:1;display:flex;flex-direction:column;min-width:0;padding:10px 14px;overflow:auto}
.banner{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:10px 12px;background:#2b233a;border:1px solid #6e40c9;border-radius:8px;margin-bottom:10px}
.hidden{display:none!important}
.tabs{display:flex;gap:6px;border-bottom:1px solid #303440;margin-bottom:10px}
.tab{background:transparent;border:none;border-bottom:2px solid transparent;color:#9da5b4;padding:7px 12px;cursor:pointer;font-size:13px}
.tab.active{color:#fff;border-bottom-color:#388bfd;font-weight:600}
.tab-panel{display:none;flex:1;min-height:0;flex-direction:column}
.tab-panel.active{display:flex}
.grid2{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}
.grid2 label{display:flex;flex-direction:column;gap:4px;font-size:11.5px;color:#9da5b4}
.span2{grid-column:span 2}
.inline-row{display:flex;gap:6px;align-items:center}
.inline-row input{flex:1}
.script-switcher,.snippet-bar{display:flex;flex-wrap:wrap;gap:5px;margin-bottom:8px}
.chip{background:#252932;border:1px solid #343a47;color:#c9d1d9;border-radius:6px;padding:4px 9px;font-size:11.5px;cursor:pointer}
.chip.active{background:#1f6feb;border-color:#388bfd;color:#fff}
.code-area{width:100%;min-height:280px;flex:1;font-family:"JetBrains Mono",Consolas,monospace;font-size:13px;line-height:1.55;resize:vertical}
.code-area.tall{min-height:420px}
.pages-box{margin-top:12px;border:1px solid #303440;border-radius:8px;padding:10px;background:#1c1f26}
.pages-head{display:flex;justify-content:space-between;align-items:center;margin-bottom:8px}
.page-row{display:grid;grid-template-columns:1fr 1fr 1.2fr 0.8fr auto auto;gap:6px;margin-bottom:6px;align-items:center}
.debug-controls{display:flex;flex-wrap:wrap;gap:8px;margin-bottom:10px}
.diag-box{padding:8px 10px;border-radius:6px;background:#2b2316;border:1px solid #d29922;margin-bottom:8px;font-size:12px;white-space:pre-wrap}
.diag-box.err{background:#321a1d;border-color:#f85149}
.debug-split{display:grid;grid-template-columns:1fr 1fr;gap:10px;flex:1;min-height:260px}
.debug-col{display:flex;flex-direction:column;border:1px solid #303440;border-radius:8px;background:#121418;overflow:hidden}
.col-title{padding:6px 10px;background:#1c1f26;border-bottom:1px solid #303440;font-size:12px;font-weight:600}
.out-pre{margin:0;padding:10px;overflow:auto;flex:1;font:12px/1.45 Consolas,monospace;white-space:pre-wrap;word-break:break-all}
.muted{color:#8b949e;font-size:11.5px}
.pad{padding:10px}.pad-bottom{padding-bottom:8px}
.toast{position:fixed;right:18px;bottom:18px;background:#238636;color:#fff;padding:8px 14px;border-radius:8px;font-size:12.5px;z-index:99}
.toast.err{background:#da3633}
.guide-dialog{width:min(820px,94vw);max-height:84vh;background:#1e222a;color:#e6e8ed;border:1px solid #384050;border-radius:10px;padding:12px}
.guide-head{display:flex;justify-content:space-between;align-items:center;margin-bottom:8px}
.guide-cards{max-height:66vh;overflow:auto;display:flex;flex-direction:column;gap:8px}
.guide-card{border:1px solid #303440;background:#14171c;border-radius:8px;padding:9px 10px}
.guide-card-head{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-bottom:4px}
.guide-card pre{margin:6px 0 0;padding:6px 8px;background:#0e1014;border-radius:6px;font:11.5px/1.4 Consolas,monospace;white-space:pre-wrap;word-break:break-all}
.modal-pre{max-height:65vh;background:#121418;border-radius:8px}
@media(max-width:860px){.workspace{flex-direction:column}.sidebar{width:100%;max-height:190px}.grid2,.debug-split{grid-template-columns:1fr}.span2{grid-column:span 1}.page-row{grid-template-columns:1fr 1fr}}
''';
}
