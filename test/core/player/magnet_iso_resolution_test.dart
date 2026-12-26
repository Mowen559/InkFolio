import 'package:deepcloud_mobile/core/player/disc/disc_playback_resolver.dart';
import 'package:deepcloud_mobile/core/player/magnet/magnet_models.dart';
import 'package:deepcloud_mobile/core/toolkits/magnet_toolkit_router.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('TorrentFileItem treats .iso/.ISO as disc image and playable video', () {
    const iso = TorrentFileItem(
      fileIndex: 0,
      fileName: 'Movie.Remux.ISO',
      fileSize: 42 * 1024 * 1024 * 1024,
      subPath: 'Movie/Movie.Remux.ISO',
    );
    const nfo = TorrentFileItem(fileIndex: 1, fileName: 'readme.nfo', fileSize: 1024, subPath: '');
    expect(iso.isDiscImage, isTrue);
    expect(iso.isVideo, isTrue);
    expect(nfo.isDiscImage, isFalse);
    expect(nfo.isVideo, isFalse);

    const meta = TorrentMetadataResult(
      torrentPath: 'abc.torrent',
      multiFile: true,
      fileCount: 2,
      files: [iso, nfo],
    );
    expect(meta.videoFiles.map((e) => e.fileName).toList(), ['Movie.Remux.ISO']);
  });

  test('DiscPlaybackResolver matches daemon /serve streams via fileNameHint', () {
    expect(
      DiscPlaybackResolver.isDiscTarget(
        'http://127.0.0.1:8080/torrents/abc/files/0/serve',
        fileNameHint: 'BluRay.Disk1.iso',
      ),
      isTrue,
    );
    expect(
      DiscPlaybackResolver.isDiscTarget(
        'http://127.0.0.1:8080/torrents/abc/files/0/serve',
        fileNameHint: 'Episode01.mkv',
      ),
      isFalse,
    );
    expect(
      DiscPlaybackResolver.isDiscTarget('http://127.0.0.1:8080/torrents/abc/files/0/serve'),
      isFalse,
    );
  });

  test('MagnetStreamResult preserves fileName and router handles empty params safely', () async {
    final res = MagnetStreamResult.fromMap({
      'taskId': '9',
      'streamUrl': 'http://127.0.0.1:8080/torrents/abc/files/0/serve',
      'engineId': 'http_daemon',
      'fileName': 'Sintel.iso',
    });
    expect(res.fileName, 'Sintel.iso');

    final emptyRes = await MagnetToolkitRouter.query('resolveFilePlay', {});
    expect((emptyRes as Map)['url'], '');
  });
}
