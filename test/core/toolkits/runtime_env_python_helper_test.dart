import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/toolkits/runtime_env_python_helper.dart';

void main() {
  test('enableEmbeddableSitePackages uncomments import site and adds Lib/site-packages', () async {
    final tmp = await Directory.systemTemp.createTemp('py_pth_test_');
    try {
      final pth = File(p.join(tmp.path, 'python312._pth'));
      await pth.writeAsString('python312.zip\n.\n\n#import site\n');

      final changed = await RuntimeEnvPythonHelper.enableEmbeddableSitePackages(tmp);
      expect(changed, isTrue);

      final updated = await pth.readAsString();
      expect(updated, contains('Lib\\site-packages'));
      expect(updated, contains('\nimport site\n'));
      expect(updated, isNot(contains('#import site')));

      // 二次调用幂等
      expect(await RuntimeEnvPythonHelper.enableEmbeddableSitePackages(tmp), isFalse);
    } finally {
      await tmp.delete(recursive: true);
    }
  });

  test('isWindowsStoreStub catches WindowsApps python aliases', () {
    expect(
      RuntimeEnvPythonHelper.isWindowsStoreStub(
        r'C:\Users\demo\AppData\Local\Microsoft\WindowsApps\python.exe',
      ),
      isTrue,
    );
    expect(
      RuntimeEnvPythonHelper.isWindowsStoreStub(r'C:\Python312\python.exe'),
      isFalse,
    );
  });

  test('resolveManifestArtifact picks platform artifact from artifacts map', () {
    final art = RuntimeEnvPythonHelper.resolveManifestArtifact(
      {
        'version': '3.12.8-r1',
        'artifacts': {
          'windows-x64': {
            'url': 'https://gh-proxy.com/https://raw.githubusercontent.com/Mowen559/lib/main/python/py-win.zip',
            'backupUrls': ['https://fastly.jsdelivr.net/gh/Mowen559/lib@main/python/py-win.zip'],
            'sha256': 'ABCDEF',
          },
        },
      },
      'windows-x64',
    );
    expect(art, isNotNull);
    expect(art!.urls.length, 2);
    expect(art.sha256, 'abcdef');
    expect(art.fileName, 'py-win.zip');
  });

  test('installPythonDepsResilient isolates C-extension failure and preserves core packages', () async {
    final calls = <List<String>>[];
    final res = await RuntimeEnvPythonHelper.installPythonDepsResilient(
      exe: r'C:\Python312\python.exe',
      targetPkgs: ['lxml', 'requests', 'beautifulsoup4'],
      enableSiteFix: false,
      runner: (_, args) async {
        calls.add(args);
        if (args.contains('--version')) return (exitCode: 0, stdout: 'pip 24.0', stderr: '');
        if (args.contains('lxml')) {
          return (exitCode: 1, stdout: '', stderr: 'Microsoft Visual C++ 14.0 or greater is required');
        }
        return (exitCode: 0, stdout: 'ok', stderr: '');
      },
    );
    expect(res['ok'], isFalse);
    expect(res['partial'], isTrue);
    expect(res['installed'], ['requests', 'beautifulsoup4']);
    expect((res['failed'] as Map).containsKey('lxml'), isTrue);
    // 确认未盲目带 --upgrade
    for (final c in calls.where((a) => a.contains('install'))) {
      expect(c.contains('--upgrade'), isFalse);
    }
  });

  test('installPythonDepsResilient runs ensurepip when pip is missing', () async {
    var hasPip = false;
    final res = await RuntimeEnvPythonHelper.installPythonDepsResilient(
      exe: r'C:\Python312\python.exe',
      targetPkgs: ['requests'],
      enableSiteFix: false,
      runner: (_, args) async {
        if (args.contains('--version')) {
          return hasPip
              ? (exitCode: 0, stdout: 'pip 24.0', stderr: '')
              : (exitCode: 1, stdout: '', stderr: 'No module named pip');
        }
        if (args.contains('ensurepip')) {
          hasPip = true;
          return (exitCode: 0, stdout: 'ok', stderr: '');
        }
        return (exitCode: 0, stdout: 'ok', stderr: '');
      },
    );
    expect(res['ok'], isTrue);
    expect(res['installed'], ['requests']);
  });

  test('installPythonDepsResilient retries with --user on permission error and reports PEP 668', () async {
    var retriedUser = false;
    final permRes = await RuntimeEnvPythonHelper.installPythonDepsResilient(
      exe: r'C:\Program Files\Python312\python.exe',
      targetPkgs: ['requests'],
      enableSiteFix: false,
      runner: (_, args) async {
        if (args.contains('--version')) return (exitCode: 0, stdout: 'pip 24.0', stderr: '');
        if (!args.contains('--user')) {
          return (exitCode: 1, stdout: '', stderr: 'PermissionError: Access is denied');
        }
        retriedUser = true;
        return (exitCode: 0, stdout: 'ok', stderr: '');
      },
    );
    expect(retriedUser, isTrue);
    expect(permRes['ok'], isTrue);

    final pepRes = await RuntimeEnvPythonHelper.installPythonDepsResilient(
      exe: '/usr/bin/python3',
      targetPkgs: ['requests'],
      enableSiteFix: false,
      runner: (_, args) async {
        if (args.contains('--version')) return (exitCode: 0, stdout: 'pip 24.0', stderr: '');
        return (exitCode: 1, stdout: '', stderr: 'error: externally-managed-environment');
      },
    );
    expect(pepRes['ok'], isFalse);
    expect('${pepRes['message']}', contains('PEP 668'));
  });
}
