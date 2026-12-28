import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/player_kernel_preferences.dart';

void main() {
  tearDown(() => PlayerKernelPreferences.instance.resetForTest());

  test('播放内核偏好默认 libmpv，可持久化切换海阔兼容内核', () async {
    final prefs = PlayerKernelPreferences.instance;
    prefs.resetForTest();
    final store = <String, String>{};
    prefs.debugReaderOverride = (key) async => store[key];
    prefs.debugWriterOverride = (key, value) async {
      store[key] = value;
    };

    await prefs.ensureLoaded(force: true);
    expect(prefs.mode, PlayerKernelMode.mediaKit);
    expect(prefs.hikerCompatEnabled, isFalse);

    await prefs.setHikerCompatEnabled(true);
    expect(prefs.mode, PlayerKernelMode.hikerCompat);
    expect(store[PlayerKernelPreferences.storageKey], 'hiker_compat');

    prefs.resetForTest();
    prefs.debugReaderOverride = (key) async => store[key];
    prefs.debugWriterOverride = (key, value) async {
      store[key] = value;
    };
    await prefs.ensureLoaded(force: true);
    expect(prefs.mode, PlayerKernelMode.hikerCompat);

    await prefs.setHikerCompatEnabled(false);
    expect(store[PlayerKernelPreferences.storageKey], 'libmpv');
  });
}
