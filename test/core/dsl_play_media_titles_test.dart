import 'package:deepcloud_mobile/core/dsl/dsl_play_payload_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('resolveMediaTitles honors explicit seriesTitle and maps title to episodeTitle', () {
    final res = DslPlayPayloadHelper.resolveMediaTitles(
      act: {
        'title': '第01集',
        'seriesTitle': '道诡异仙',
      },
      scope: const {},
      fallbackName: '云深',
    );
    expect(res.seriesTitle, '道诡异仙');
    expect(res.episodeTitle, '第01集');
    expect(res.fullTitle, '道诡异仙 第01集');
  });

  test('resolveMediaTitles falls back to state.detail.title when explicit seriesTitle is absent', () {
    final res = DslPlayPayloadHelper.resolveMediaTitles(
      act: {'title': '第03集'},
      scope: {
        'state': {
          'detail': {'title': '庆余年'},
        },
      },
      fallbackName: '云深',
    );
    expect(res.seriesTitle, '庆余年');
    expect(res.episodeTitle, '第03集');
  });

  test('resolveMediaTitles remains compatible with legacy title + episodeTitle payloads', () {
    final res = DslPlayPayloadHelper.resolveMediaTitles(
      act: {
        'title': '三体',
        'episodeTitle': '第05集',
      },
      scope: const {},
      fallbackName: '影客',
    );
    expect(res.seriesTitle, '三体');
    expect(res.episodeTitle, '第05集');
  });
}
