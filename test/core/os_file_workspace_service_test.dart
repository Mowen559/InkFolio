import 'dart:io';
import 'package:deepcloud_mobile/core/device/device_style_profile.dart';
import 'package:deepcloud_mobile/core/platform/os_file_workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  final service = OsFileWorkspaceService.instance;
  late Directory sandboxDir;
  late Directory outsideDir;

  setUp(() async {
    service.resetForTesting();
    sandboxDir = Directory.systemTemp.createTempSync('dc_file_sandbox_');
    outsideDir = Directory.systemTemp.createTempSync('dc_file_outside_');
    File(p.join(outsideDir.path, 'secret.txt')).writeAsStringSync('outside');

    final mem = <String, String>{};
    service.debugVarReaderOverride = (k) async => mem[k];
    service.debugVarWriterOverride = (k, v) async => mem[k] = v;
    service.debugSandboxRootsOverride = [
      OsFileRoot(id: 'sandbox', label: '沙盒目录', path: p.canonicalize(sandboxDir.path)),
    ];
  });

  tearDown(() {
    service.resetForTesting();
    if (sandboxDir.existsSync()) sandboxDir.deleteSync(recursive: true);
    if (outsideDir.existsSync()) outsideDir.deleteSync(recursive: true);
  });

  test('lists, renames, and deletes within sandbox while blocking path traversal and root deletion', () async {
    await service.init(profile: DeviceStyleProfile.mobilePhone, force: true);

    final sub = Directory(p.join(sandboxDir.path, 'demo_dir'))..createSync();
    final sample = File(p.join(sub.path, 'note.txt'))..writeAsStringSync('hello');

    final entries = await service.listDirectory(sandboxDir.path);
    expect(entries.length, 1);
    expect(entries.first.isDirectory, isTrue);

    final renamed = await service.renameEntry(sample.path, 'renamed.txt');
    expect(File(renamed).existsSync(), isTrue);

    // 防路径逃逸 (`..`)
    await expectLater(
      service.validateSafePath(p.join(sandboxDir.path, '..', p.basename(outsideDir.path), 'secret.txt')),
      throwsA(isA<OsFileWorkspaceException>().having((e) => e.code, 'code', 'FILE_PATH_NOT_GRANTED')),
    );

    // 禁止直接删除根目录
    await expectLater(
      service.deleteEntry(sandboxDir.path),
      throwsA(isA<OsFileWorkspaceException>().having((e) => e.code, 'code', 'FILE_ROOT_DELETE_FORBIDDEN')),
    );

    // 移动端不允许授予外部目录
    await expectLater(
      service.grantDirectory(outsideDir.path, profile: DeviceStyleProfile.mobilePhone),
      throwsA(isA<OsFileWorkspaceException>().having((e) => e.code, 'code', 'MOBILE_SANDBOX_ONLY')),
    );

    // 桌面端显式授权外部目录后允许访问
    await service.grantDirectory(outsideDir.path, profile: DeviceStyleProfile.windowsDesktop);
    final outsideEntries = await service.listDirectory(outsideDir.path);
    expect(outsideEntries.any((e) => e.name == 'secret.txt'), isTrue);

    await service.deleteEntry(renamed);
    expect(File(renamed).existsSync(), isFalse);
  });
}
