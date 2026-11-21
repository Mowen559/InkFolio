import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/models/audio_metadata_cleaner.dart';

void main() {
  group('AudioMetadataCleaner 深度测试', () {
    test('清洗海阔原生带有 HTML 与引导词的复杂标题', () {
      const raw1 = '""""<small><b><font color="#FFFFFF">▶ 点击播放</font></b></small>';
      expect(
        AudioMetadataCleaner.cleanTitle(raw1, fallbackTitle: '溜声音乐'),
        '溜声音乐',
      );

      const raw2 = '""""<small><b><font color="#FFFFFF">▶ 点击播放</font></b></small> 晴天 - 周杰伦.mp3';
      expect(
        AudioMetadataCleaner.cleanTitle(raw2),
        '晴天 - 周杰伦',
      );

      const raw3 = '""七里香""';
      expect(AudioMetadataCleaner.cleanTitle(raw3), '七里香');
    });

    test('清洗歌手名与转义符', () {
      const artist = '<b>周杰伦&amp;方文山</b>';
      expect(AudioMetadataCleaner.cleanArtist(artist), '周杰伦&方文山');

      expect(AudioMetadataCleaner.cleanArtist('', fallbackArtist: '群星'), '群星');
    });
  });
}
