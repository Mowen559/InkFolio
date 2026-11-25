import 'dart:async';
import 'dart:io';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE hk_storage '
        '(storage_key TEXT PRIMARY KEY, storage_value TEXT, update_time INTEGER)');
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  final rule = HikerRule(
      id: 'worker-demo', title: 'Worker fixture', url: 'hiker://empty');

  test(
      'rule work leaves the root event loop running and persists ordered state',
      () async {
    final worker = HikerIsolateRunner(rule: rule);
    addTearDown(worker.dispose);
    await worker.initSandbox(
        currentUrl: rule.url, keyword: '测试', myType: 'search');
    var ticks = 0;
    final timer =
        Timer.periodic(const Duration(milliseconds: 10), (_) => ticks++);
    try {
      final items = await worker.executeCode('''
js:
var end = Date.now() + 400;
while (Date.now() < end) {}
putMyVar('probe', 'value');
putMyVar('stale', 'remove me');
clearMyVar('stale');
setPageParams({step: 'detail'});
setResult([{title: MY_TYPE + ':' + MY_KEYWORD}]);
''');
      expect(items.single.title, 'search:测试');
      expect(ticks, greaterThan(10));
      expect(worker.pageParams['step'], 'detail');
      expect(
          await AppDatabase.instance.getVar('Worker fixture@probe'), 'value');
      expect(await AppDatabase.instance.getVar('Worker fixture@stale'), isNull);
    } finally {
      timer.cancel();
    }
  });

  test('fetchCodeByWebView and fcbw return synchronously to QuickJS', () async {
    var requests = 0;
    final worker = HikerIsolateRunner(
      rule: rule,
      webViewFetcher: (url, options) async {
        requests++;
        expect(url, startsWith('https://example.test/'));
        expect(options['headers'], {'Referer': 'https://example.test/'});
        expect(options['checkJs'], contains('function'));
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return '<main>rendered-$requests</main>';
      },
    );
    addTearDown(worker.dispose);
    await worker.initSandbox(currentUrl: rule.url);
    final items = await worker.executeCode('''
js:
var opts = {timeout: 1000, headers: {Referer: 'https://example.test/'},
            checkJs: function() { return true }};
var first = fcbw('https://example.test/first', opts);
var second = fetchCodeByWebView('https://example.test/second', opts);
setResult([{title: pdfh(first, 'main&&Text') + '/' + pdfh(second, 'main&&Text')}]);
''');
    expect(items.single.title, 'rendered-1/rendered-2');
    expect(worker.webViewRequests, 2);
    expect(worker.webViewFailures, 0);
  });

  test('shares host cookies across page workers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path == '/write') {
        request.response.cookies.add(Cookie('page_session', 'from-home'));
        request.response.write('stored');
      } else {
        request.response.write((request.headers['cookie'] ?? const <String>[]).join('; '));
      }
      await request.response.close();
    });
    final address = 'http://127.0.0.1:${server.port}';
    final home = HikerIsolateRunner(rule: rule);
    final detail = HikerIsolateRunner(rule: rule);
    addTearDown(home.dispose);
    addTearDown(detail.dispose);
    await home.initSandbox(currentUrl: rule.url);
    final written = await home.executeCode(
      "js:setResult([{title:request('$address/write')}]);",
    );
    expect(written.single.title, 'stored');
    home.dispose();

    await detail.initSandbox(currentUrl: rule.url);
    final read = await detail.executeCode(
      "js:setResult([{title:request('$address/read')}]);",
    );
    expect(read.single.title, contains('page_session=from-home'));
  }, skip: !(Platform.isWindows || Platform.isLinux));

  test('disposing a session cancels an outstanding WebView request', () async {
    final entered = Completer<void>();
    final response = Completer<String>();
    final worker = HikerIsolateRunner(
      rule: rule,
      webViewFetcher: (_, __) {
        entered.complete();
        return response.future;
      },
    );
    addTearDown(worker.dispose);
    await worker.initSandbox(currentUrl: rule.url);
    final execution = worker.executeCode(
      "js:setResult([{title:fcbw('https://example.test/', {timeout: 1000})}]);",
    );
    final cancelled = expectLater(execution, throwsStateError);
    await entered.future.timeout(const Duration(seconds: 6));
    worker.dispose();
    await cancelled;
    response.complete('<html>late</html>');
    await worker.closed.timeout(const Duration(seconds: 5));
  });
}
