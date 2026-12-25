import 'package:deepcloud_mobile/core/history/history_display_formatter.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/presentation/components/browser/quark_browser_models.dart';
import 'package:deepcloud_mobile/presentation/components/browser/quark_browser_start_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses x5Play JS object literal with unquoted keys and preserves exact headers', () {
    const raw =
        'x5Play://{urls:["https://v3-cha.toutiaovod.com/abc/?bba.mp4","https://cloud.video.taobao.com/play/1.mp4"],'
        'names:["1080P","备用1080P"],'
        'headers:[{"User-Agent":"Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36","Referer":"https://dbxys.cc/"}]}';

    final entries = HikerActionParser.parsePlaybackPayload(raw);
    expect(entries.length, 2);
    expect(entries[0].label, '1080P');
    expect(entries[0].url, 'https://v3-cha.toutiaovod.com/abc/?bba.mp4');
    expect(entries[0].headers['Referer'], 'https://dbxys.cc/');
    expect(entries[0].headers['User-Agent'], contains('Android 13'));
    expect(entries[1].label, '备用1080P');
    expect(entries[1].url, 'https://cloud.video.taobao.com/play/1.mp4');
    expect(entries[1].headers['Referer'], 'https://dbxys.cc/');

    final nav = HikerActionParser.parseNavigation(raw);
    expect(nav.kind, HikerNavKind.video);
  });

  test('HistoryDisplayFormatter never displays raw x5Play JSON payload as player title', () {
    final res = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: 'x5Play://{urls:["https://v3-cha.toutiaovod.com/abc/?bba.mp4"]}',
      ruleTitle: '大白熊影视',
    );
    expect(res.seriesTitle, '大白熊影视');
    expect(res.seriesTitle.contains('x5Play://'), isFalse);
  });

  testWidgets('QuarkBrowserStartPage does not overflow on ultra-narrow width (~110px)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 110,
            height: 480,
            child: QuarkBrowserStartPage(
              engines: const [
                QuarkEngineOption(label: '必应搜索', urlTemplate: 'https://bing.com?q=%s'),
              ],
              activeEngine: const QuarkEngineOption(label: '必应搜索', urlTemplate: 'https://bing.com?q=%s'),
              shortcuts: const [],
              onSelectEngine: (_) {},
              onSubmitSearch: (_) {},
              onOpenShortcut: (_) {},
              onAddShortcut: () {},
              onDeleteShortcut: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
