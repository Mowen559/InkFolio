import 'dart:convert';
import '../ui_assets/ui_asset_catalog.dart';
import '../ui_assets/ui_asset_query.dart';
import '../kernel/contribution_models.dart';
import '../kernel/contribution_registry.dart';
import '../rules/deep_app_dev_guide.dart';
import 'generated_oss_widgets.g.dart';
import 'generated_ui_kit_blocks.g.dart';

/// 墨海统一能力字典与场景 UI 积木源（单一事实源，供 MCP / Web IDE / 客户端编辑器共用）
class HostCapabilityCatalog {
  HostCapabilityCatalog._();

  static Map<String, dynamic> queryAssets(Map<String, dynamic> args,
          {ContributionRegistry? registry}) =>
      UiAssetQuery.run(
          UiAssetCatalog(
              packages:
                  (registry ?? ContributionRegistry.instance).uiAssetPackages),
          args);

  static List<Map<String, String>> get uiBlocks => kGeneratedUiKitBlocks;

  static const List<Map<String, String>> hikerHostApis = [
    {
      'id': 'hiker_fetch',
      'title': 'fetch(url, options)',
      'category': 'hiker_api',
      'summary': '同步 HTTP GET/POST 请求，支持自定义请求头',
      'snippet':
          "var html = fetch(MY_URL, { headers: { 'User-Agent': MOBILE_UA } });"
    },
    {
      'id': 'hiker_request',
      'title': 'request(url, options)',
      'category': 'hiker_api',
      'summary': '支持完整 method/body/cookie 返回的同步请求',
      'snippet': "var res = request(MY_URL, { method: 'POST', body: 'a=1' });"
    },
    {
      'id': 'hiker_pdfa',
      'title': 'pdfa(html, selector)',
      'category': 'hiker_api',
      'summary': '按海阔选择器提取 HTML 节点数组',
      'snippet': "var list = pdfa(html, '.list&&li');"
    },
    {
      'id': 'hiker_pdfh',
      'title': 'pdfh(html, selector)',
      'category': 'hiker_api',
      'summary': '提取单个节点文本或属性值',
      'snippet': "var title = pdfh(it, 'a&&title||Text');"
    },
    {
      'id': 'hiker_pd',
      'title': 'pd(html, selector, baseUrl)',
      'category': 'hiker_api',
      'summary': '提取相对 URL 并自动补全为绝对链接',
      'snippet': "var href = pd(it, 'a&&href');"
    },
    {
      'id': 'hiker_var',
      'title': 'putVar / getVar / clearVar',
      'category': 'hiker_api',
      'summary': '持久化变量读写与清除（支持跨规则共享状态）',
      'snippet': "putVar('token_key', 'val'); var v = getVar('token_key', '');"
    },
    {
      'id': 'hiker_result',
      'title': 'setResult(d)',
      'category': 'hiker_api',
      'summary': '向客户端提交渲染结果数组 d',
      'snippet':
          "d.push({ title: title, pic_url: pic, desc: desc, url: href, col_type: 'movie_3' });\nsetResult(d);"
    },
    {
      'id': 'hiker_ui',
      'title': 'toast / confirm / log',
      'category': 'hiker_api',
      'summary': '轻提示、确认弹窗与调试台输出',
      'snippet': "toast('操作成功'); log({ count: d.length });"
    },
  ];

  static const List<Map<String, String>> dslPrimitives = [
    {
      'id': 'prim_call_role',
      'title': 'callRole 按生态角色调度服务',
      'category': 'dsl_primitive',
      'summary':
          '按 stream-resolver / metadata-provider / tracker-provider / widget-provider 跨小程序调用并安全降级',
      'snippet':
          '{"op":"callRole","role":"stream-resolver","pipeline":"resolveSharePlay","params":{"url":"\${item.url}"},"fallback":"\${item.url}"}'
    },
    {
      'id': 'prim_local_vault',
      'title': 'localVault 本机凭据隔离库',
      'category': 'dsl_primitive',
      'summary': '按 namespace 动态读写本机账号凭据并自动注册媒体防盗链请求头',
      'snippet':
          '{"op":"hostQuery","target":"localVault","action":"get","namespace":"netdisk","key":"quark"}'
    },
    {
      'id': 'prim_list_providers',
      'title': 'listProviders 列举已装能力提供方',
      'category': 'dsl_primitive',
      'summary': '查询本机已安装的生态角色服务提供方与管道清单',
      'snippet': '{"op":"hostQuery","target":"listProviders"}'
    },
    {
      'id': 'prim_poll_pipeline',
      'title': 'pollPipeline 条件轮询动作',
      'category': 'dsl_primitive',
      'summary': '配合 QrCode 扫码周期轮询状态管道直至匹配结束条件',
      'snippet':
          '{"type":"pollPipeline","pipeline":"qrPoll","intervalMs":1800,"maxAttempts":30,"until":"\${response.data.state}","untilEquals":"confirmed"}'
    },
    {
      'id': 'prim_capture_web',
      'title': 'captureWebCredential 网页凭据拾取',
      'category': 'dsl_primitive',
      'summary': '打开隔离 WebView 自动拾取登录域名 Cookie / localStorage Token',
      'snippet':
          '{"type":"captureWebCredential","url":"https://example.invalid/login","cookieDomains":["example.invalid"],"matchCookieKeys":["token"]}'
    },
    {
      'id': 'prim_node_worker',
      'title': 'nodeWorker 中立 Node 沙箱透传',
      'category': 'dsl_primitive',
      'summary': '将路径与请求参数透传至独立的猫源/脚本 Node Worker 运行时',
      'snippet':
          '{"op":"hostQuery","target":"nodeWorker","action":"call","sourceId":"\${state.activeSourceId}","path":"/home","method":"POST"}'
    },
    {
      'id': 'prim_python_spider',
      'title': 'pythonSpider 中立 Python 爬虫调用',
      'category': 'dsl_primitive',
      'summary': '调用端侧 Python Spider 并自动注入 localVault 凭据到 extend',
      'snippet':
          '{"op":"hostQuery","target":"pythonSpider","action":"invoke","pyPath":"\${params.pyPath}","method":"homeContent","vaultNamespace":"netdisk"}'
    },
    {
      'id': 'prim_jar_bridge',
      'title': 'androidJarBridge Android Jar 能力探针',
      'category': 'dsl_primitive',
      'summary': '查询平台是否支持 Android Dalvik .jar 爬虫并安全降级提示',
      'snippet':
          '{"op":"hostQuery","target":"androidJarBridge","action":"checkSupport"}'
    },
    {
      'id': 'prim_declarative_transforms',
      'title': 'v3 零 JS 纯声明式数据变换六算子',
      'category': 'dsl_primitive',
      'summary': '支持 filter / sort / mapFields / slice / dedup / merge 跨端离线管道变换',
      'snippet':
          '[{"op":"filter","where":{"field":"ok","cmp":"eq","value":true}},{"op":"sort","by":"score","order":"desc"},{"op":"dedup","by":"id","keep":"first"},{"op":"slice","offset":0,"limit":20}]'
    },
    {
      'id': 'prim_web_embed_cmd',
      'title': 'WebEmbed + webCommand 浏览器运行时指令',
      'category': 'dsl_primitive',
      'summary': '在自由页内嵌 WebEmbed 并下发 loadUrl/goBack/goForward/reload/stop/setUa/openMedia/clearSiteData/syncCookie/setTabMuted/closeTab',
      'snippet':
          '{"type":"webCommand","targetId":"browser_view","command":"navigate","url":"https://example.invalid"}'
    },
    {
      'id': 'prim_lan_rpc',
      'title': 'lanRpc Android 局域网异构算力协同',
      'category': 'dsl_primitive',
      'summary': '桌面发现局域网 Android 设备，经手机端确认授信令牌后代理执行 JAR / .so 爬虫',
      'snippet':
          '{"op":"hostQuery","target":"lanRpc","action":"discoverPeers","fallback":[]}'
    },
    {
      'id': 'prim_resource_store',
      'title': 'resourceStore 订阅资源包与外部源持久化',
      'category': 'dsl_primitive',
      'summary': '统一写入、关联 packId 并同步 TVBox/CatVod 订阅资源包与备用地址',
      'snippet':
          '{"op":"hostQuery","target":"resourceStore","action":"upsertBatch","items":"\${response.data.items}"}'
    },
  ];

  static List<Map<String, dynamic>> listInstalledProviders(
      {ContributionRegistry? registry}) {
    final reg = registry ?? ContributionRegistry.instance;
    final out = <Map<String, dynamic>>[];
    for (final role in DeepAppDevGuide.ecosystemRoles) {
      for (final ContributedProviderDescriptor p
          in reg.providers.listByRole(role, onlyEnabled: true)) {
        out.add({
          'providerId': p.providerId,
          'contributionId': p.id,
          'role': p.role,
          'pipeline': p.pipeline,
          'description': p.description,
          'priority': p.priority,
        });
      }
    }
    return out;
  }

  static List<Map<String, dynamic>> listInstalledExternalUiBlocks(
      {ContributionRegistry? registry}) {
    final reg = registry ?? ContributionRegistry.instance;
    final packages = reg.uiAssetPackages;
    if (packages.isEmpty) return const [];
    final catalog = UiAssetCatalog(packages: packages);
    final out = <Map<String, dynamic>>[];
    for (final a in catalog.assets) {
      final src = a['source'];
      if (src is! Map || src['kind'] != 'provider') continue;
      final id = a['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      out.add({
        'id': id,
        'providerId': src['providerId']?.toString() ?? '',
        'localId': src['localId']?.toString() ?? '',
        'version': src['version']?.toString() ?? '',
        'kind': a['kind']?.toString() ?? 'block',
        'title': a['title']?.toString() ?? id,
        'description': a['description']?.toString() ?? '',
        'tags': a['tags'] is List ? List.from(a['tags'] as List) : const [],
        'parameters': a['parameters'] ?? const {},
        'refSnippet': jsonEncode({
          'id': 'ref_${src['localId'] ?? 'ext'}',
          'type': 'BlockRef',
          'props': {'block': id},
        }),
      });
    }
    return out;
  }

  static Map<String, dynamic> query({
    String category = 'all',
    String query = '',
    ContributionRegistry? registry,
  }) {
    final cat = category.trim().toLowerCase();
    final q = query.trim().toLowerCase();
    bool match(Map<String, dynamic> m) {
      if (q.isEmpty) return true;
      return '${m['id'] ?? ''} ${m['title'] ?? ''} ${m['summary'] ?? ''} ${m['description'] ?? ''} ${m['role'] ?? ''}'
          .toLowerCase()
          .contains(q);
    }

    final includeAll = cat.isEmpty || cat == 'all';
    final blocks =
        (includeAll || cat == 'ui') ? uiBlocks.where(match).toList() : const [];
    final hiker = (includeAll || cat == 'hiker_api')
        ? hikerHostApis.where(match).toList()
        : const [];
    final dsl = (includeAll || cat == 'dsl_primitive')
        ? dslPrimitives.where(match).toList()
        : const [];
    final providers = (includeAll || cat == 'role_provider')
        ? listInstalledProviders(registry: registry).where(match).toList()
        : const [];
    final externalBlocks = (includeAll || cat == 'external_ui_blocks')
        ? listInstalledExternalUiBlocks(registry: registry).where(match).toList()
        : const [];
    final ossWidgets = (includeAll || cat == 'oss_widgets')
        ? kGeneratedOssWidgets
            .where((w) => q.isEmpty || '${w['type']} ${w['library']} ${w['widget']} ${w['summary']}'.toLowerCase().contains(q))
            .toList()
        : const [];

    return {
      'category': cat.isEmpty ? 'all' : cat,
      'ecosystemRoles': DeepAppDevGuide.ecosystemRoles,
      'uiBlocks': blocks,
      'externalUiBlocks': externalBlocks,
      'ossLibraries': (includeAll || cat == 'oss_widgets') ? kGeneratedOssLibraries : const [],
      'ossWidgets': ossWidgets,
      'hikerHostApis': hiker,
      'dslPrimitives': dsl,
      'installedRoleProviders': providers,
    };
  }

  static String buildMarkdownForUiKit({ContributionRegistry? registry}) {
    final extBlocks = listInstalledExternalUiBlocks(registry: registry);
    final buf = StringBuffer()
      ..writeln('# 墨海通用组件库与场景积木 (`toolkit-ui-kit` / `toolkit-ui-blocks-hub`)')
      ..writeln()
      ..writeln('> 本积木库覆盖内置场景积木与通过 `contributes.uiAssets` 导出的跨规则通用小组件。')
      ..writeln()
      ..writeln('## 跨规则动态引用语法（运行期 `BlockRef`）')
      ..writeln('- 格式：`{"type":"BlockRef","props":{"block":"provider:<appId>:<block|component>:<localId>","props":{...}}}`')
      ..writeln('- 能力：支持 `props.props` 覆写、`children` / `Slot` 注入、`style` 合并、事件透传（`onClick`/`onChange`/`onSubmit`/`onRemove`/`onRefresh`/`onLoadMore`/`onSearch`）及缺失/禁用降级占位提示。')
      ..writeln('- 实时查询已安装跨包小组件：`list_host_capabilities(category="external_ui_blocks")`')
      ..writeln();
    if (extBlocks.isNotEmpty) {
      buf.writeln('## 当前客户端已安装的跨规则小组件 (${extBlocks.length})');
      for (final item in extBlocks) {
        buf.writeln('- `${item['id']}` — **${item['title']}**: ${item['description']}');
      }
      buf.writeln();
    }
    for (final b in uiBlocks) {
      buf
        ..writeln('## ${b['title']} (`${b['id']}`)')
        ..writeln('- 说明: ${b['summary']}')
        ..writeln('```json')
        ..writeln(b['snippet'])
        ..writeln('```')
        ..writeln();
    }
    return buf.toString();
  }

  static String buildMarkdownForHostCapabilities(
      {ContributionRegistry? registry}) {
    final providers = listInstalledProviders(registry: registry);
    final buf = StringBuffer()
      ..writeln('# 墨海宿主基本能力函数与生态角色字典')
      ..writeln()
      ..writeln('## 1. 海阔兼容沙箱基本函数 (`Hiker JS`)')
      ..writeln();
    for (final fn in hikerHostApis) {
      buf
        ..writeln('- **${fn['title']}**: ${fn['summary']}')
        ..writeln('  ```js')
        ..writeln('  ${fn['snippet']}')
        ..writeln('  ```');
    }
    buf
      ..writeln()
      ..writeln('## 2. DeepPage DSL (v1/v2/v3) 原语、声明式算子与动作')
      ..writeln();
    for (final p in dslPrimitives) {
      buf
        ..writeln('- **${p['title']}**: ${p['summary']}')
        ..writeln('  ```json')
        ..writeln('  ${p['snippet']}')
        ..writeln('  ```');
    }
    buf
      ..writeln()
      ..writeln('## 3. 标准生态角色与当前客户端已装载服务提供方 (${providers.length})')
      ..writeln('- 支持角色: `${DeepAppDevGuide.ecosystemRoles.join('`, `')}`');
    for (final item in providers) {
      buf.writeln(
          '- `${item['role']}` -> **${item['providerId']}**.`${item['pipeline']}`: ${item['description']}');
    }
    final extBlocks = listInstalledExternalUiBlocks(registry: registry);
    buf
      ..writeln()
      ..writeln('## 4. 已安装跨规则动态 UI 小组件 (${extBlocks.length})');
    for (final item in extBlocks) {
      buf.writeln('- `${item['id']}` (**${item['title']}**): ${item['description']}');
    }
    return buf.toString();
  }
}
