import 'dart:convert';

import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('loads native aliases left in an Electron SQLite source snapshot', () {
    final rows = {
      'id': 42,
      'title': '已安装规则',
      'search_find': '',
      'searchFind': null,
      'source_json': jsonEncode({
        'name': '历史名称',
        'searchfind': 'js:setResult([]);',
        'searchurl': 'hiker://empty##**',
        'detail_find': 'js:setResult([{title:"detail"}]);',
        'sdetail_find': 'js:setResult([{title:"search detail"}]);',
        'preRule': 'js:var ready = true;',
        'pageList': [
          {'path': 'module', 'rule': 'js:module.exports = {};'},
        ],
      }),
    };

    for (final rule in [HikerRule.fromJson(rows), HikerRule.fromMap(rows)]) {
      expect(rule.title, '已安装规则');
      expect(rule.searchFind, 'js:setResult([]);');
      expect(rule.searchUrl, 'hiker://empty##**');
      expect(rule.detailFindRule, contains('title:"detail"'));
      expect(rule.sdetailFindRule, contains('title:"search detail"'));
      expect(rule.preRule, 'js:var ready = true;');
      expect(jsonDecode(rule.pages!), hasLength(1));
      expect(HikerRule.fromMap(rule.toMap()).searchFind, rule.searchFind);
    }
  });

  test('QuickJS exposes the aliases and runs native batch descriptors',
      () async {
    final rule = HikerRule.fromJson({
      'title': '沙箱测试',
      'url': 'hiker://empty',
      'searchfind': 'js:setResult([]);',
      'detail_find': 'detail-script',
      'sdetail_find': 'search-detail-script',
    });
    final engine = HikerJsEngine(rule: rule);
    addTearDown(engine.dispose);
    await engine.initSandbox(currentUrl: rule.url, myType: 'search');
    final items = await engine.executeCode('''
js:
globalThis.fetch = function(url, options) {
  return url + ':' + (options && options.method || 'GET');
};
var nativeBatch = bf([{url:'a',options:{method:'POST'}},{},{url:'b'}]);
var legacyBatch = batchFetch(['one','two'], [{method:'PUT'}, {}]);
setResult([{
  title: nativeBatch.join('|') + ';' + legacyBatch.join('|'),
  desc: [MY_RULE.searchfind === MY_RULE.searchFind, MY_RULE.detail_find, MY_RULE.sdetail_find].join('|')
}]);
''');
    expect(items.single.title, 'a:POST||b:GET;one:PUT|two:GET');
    expect(items.single.desc, 'true|detail-script|search-detail-script');
  });
}
