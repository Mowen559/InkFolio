import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/drpy/drpy_local_runner.dart';
import 'package:deepcloud_mobile/core/engine/drpy/drpy_storage_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_worker_runtime_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    DrpyLocalRunner.instance.debugSyncHttpOverride = null;
    DrpyLocalRunner.instance.debugAsyncHttpOverride = null;
    DrpyStorageHelper.clearAll();
    await DrpyLocalRunner.instance.dispose();
  });

  test('同步 drpy2 规则复用原生 Dart pdfh/pdfa/pd/xpath 与 sync req', () async {
    const sampleHtml = '''
<html><body>
  <ul class="grid">
    <li><a href="/vod/101" title="星辰大海"><img data-original="/img/101.jpg"></a><span class="tag">4K</span></li>
    <li><a href="/vod/102" title="云端之旅"><img src="/img/102.jpg"></a><span class="tag">HD</span></li>
  </ul>
  <div id="xp"><span>XPATH_OK</span></div>
</body></html>
''';
    DrpyLocalRunner.instance.debugSyncHttpOverride = (req) {
      return jsonEncode({
        'code': 200,
        'status': 200,
        'headers': {'content-type': 'text/html'},
        'content': sampleHtml,
      });
    };

    const ruleCode = r'''
module.exports = {
  home: function () {
    var html = request('https://mock.local/home');
    var items = pdfa(html, 'ul.grid&&li');
    var xp = xpath(html, '//div[@id="xp"]/span/text()');
    var list = items.map(function (it) {
      return {
        vod_id: pd(it, 'a&&href', 'https://mock.local'),
        vod_name: pdfh(it, 'a&&title'),
        vod_pic: pd(it, 'img&&data-original||src', 'https://mock.local'),
        vod_remarks: pdfh(it, 'span.tag&&Text') + ':' + xp
      };
    });
    return JSON.stringify({ class: [{ type_id: '1', type_name: '电影' }], list: list });
  },
  category: function (tid, pg) {
    return { page: Number(pg), list: [{ vod_id: 'c' + tid, vod_name: '分类' + tid }] };
  },
  detail: function (id) {
    return { list: [{ vod_id: id, vod_name: '详情:' + id }] };
  },
  search: function (wd) {
    return { list: [{ vod_id: 's1', vod_name: '搜:' + wd }] };
  },
  play: function (flag, id) {
    return { parse: 0, url: 'https://cdn.local/' + id + '.m3u8', header: { Referer: 'https://mock.local/' } };
  }
};
''';

    final loaded = await DrpyLocalRunner.instance.loadSource(
      sourceId: 'drpy_sync_1',
      sourceCodeOverride: ruleCode,
    );
    expect(loaded['ok'], isTrue);

    final home = await DrpyLocalRunner.instance.callMethod(sourceId: 'drpy_sync_1', method: 'home');
    expect(home['ok'], isTrue, reason: 'home failed: $home');
    final data = home['data'] as Map<String, dynamic>;
    expect((data['class'] as List).first['type_name'], '电影');
    final list = data['list'] as List;
    expect(list.length, 2);
    expect(list[0]['vod_id'], 'https://mock.local/vod/101');
    expect(list[0]['vod_name'], '星辰大海');
    expect(list[0]['vod_pic'], 'https://mock.local/img/101.jpg');
    expect(list[0]['vod_remarks'], '4K:XPATH_OK');
    expect(list[1]['vod_pic'], 'https://mock.local/img/102.jpg');

    final play = await DrpyLocalRunner.instance.callMethod(
      sourceId: 'drpy_sync_1',
      method: 'player',
      args: ['line1', 'ep1', []],
    );
    expect(play['ok'], isTrue);
    expect(play['data']['url'], 'https://cdn.local/ep1.m3u8');
  });

  test('异步 export default FongMi 风格模块、reqAsync 与 homeVod 自动回填', () async {
    DrpyLocalRunner.instance.debugAsyncHttpOverride = (req) async {
      final b = int.tryParse('${req['buffer'] ?? 0}') ?? 0;
      if (b == 1 || b == 2) {
        return {'code': 200, 'status': 200, 'headers': {}, 'content': base64Encode([65, 66, 67])};
      }
      return {'code': 200, 'status': 200, 'headers': {}, 'content': '{"tag":"ASYNC_OK"}'};
    };

    const esmRule = r'''
let initToken = '';
export default {
  async init(ext) {
    initToken = String(ext || '');
  },
  async home() {
    return { class: [{ type_id: 'all', type_name: '全部' }], list: [] };
  },
  async homeVod() {
    const r = await reqAsync('https://mock.local/api');
    const obj = JSON.parse(r.content);
    const b1 = await reqAsync('https://mock.local/bin', { buffer: 1 });
    const b2 = await reqAsync('https://mock.local/bin', { buffer: 2 });
    return {
      list: [{
        vod_id: 'a1',
        vod_name: obj.tag + ':' + initToken,
        vod_remarks: b1.content.join(',') + '|' + b2.content
      }]
    };
  }
};
''';

    final loaded = await NeutralWorkerRuntimeBridge.executeDrpyLocal({
      'action': 'load',
      'sourceId': 'drpy_async_1',
      'code': esmRule,
      'ext': 'EXT_TOK',
    }) as Map<String, dynamic>;
    expect(loaded['ok'], isTrue);

    final support = await NeutralWorkerRuntimeBridge.executeDrpyLocal({'action': 'checkSupport'}) as Map;
    expect(support['supported'], isTrue);

    final home = await NeutralWorkerRuntimeBridge.executeDrpyLocal({
      'action': 'call',
      'sourceId': 'drpy_async_1',
      'method': 'home',
    }) as Map<String, dynamic>;
    expect(home['ok'], isTrue);
    final item = (home['data']['list'] as List).first as Map;
    expect(item['vod_name'], 'ASYNC_OK:EXT_TOK');
    expect(item['vod_remarks'], '65,66,67|QUJD');

    await NeutralWorkerRuntimeBridge.executeDrpyLocal({'action': 'dispose'});
  });

  test('local 存储按 sourceId 严格隔离，不支持跨源串读', () async {
    const storageRule = r'''
export default {
  home() {
    local.set('shared_rule', 'token', 'VAL_' + local.get('shared_rule', 'tag'));
    return { class: [], list: [{ vod_id: '1', vod_name: local.get('shared_rule', 'token') }] };
  },
  action(act, val) {
    if (act === 'seed') { local.set('shared_rule', 'tag', val); return 'ok'; }
    if (act === 'del') { local.delete('shared_rule', 'token'); return local.get('shared_rule', 'token'); }
    return local.get('shared_rule', 'token');
  }
};
''';

    await DrpyLocalRunner.instance.loadSource(sourceId: 'src_a', sourceCodeOverride: storageRule);
    await DrpyLocalRunner.instance.loadSource(sourceId: 'src_b', sourceCodeOverride: storageRule);

    await DrpyLocalRunner.instance.callMethod(sourceId: 'src_a', method: 'action', args: ['seed', 'A'], normalize: false);
    await DrpyLocalRunner.instance.callMethod(sourceId: 'src_b', method: 'action', args: ['seed', 'B'], normalize: false);

    final homeA = await DrpyLocalRunner.instance.callMethod(sourceId: 'src_a', method: 'home');
    final homeB = await DrpyLocalRunner.instance.callMethod(sourceId: 'src_b', method: 'home');
    expect(homeA['ok'], isTrue, reason: 'homeA failed: $homeA');
    expect(homeB['ok'], isTrue, reason: 'homeB failed: $homeB');
    expect(homeA['data']['list'][0]['vod_name'], 'VAL_A');
    expect(homeB['data']['list'][0]['vod_name'], 'VAL_B');

    final delA = await DrpyLocalRunner.instance.callMethod(sourceId: 'src_a', method: 'action', args: ['del'], normalize: false);
    expect(delA['result'], '');
    final stillB = await DrpyLocalRunner.instance.callMethod(sourceId: 'src_b', method: 'action', args: ['get'], normalize: false);
    expect(stillB['result'], 'VAL_B');
  });
}
