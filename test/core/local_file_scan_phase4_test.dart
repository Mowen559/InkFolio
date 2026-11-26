import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:deepcloud_mobile/core/engine/bridge/local_script_discovery_helper.dart';
import 'package:deepcloud_mobile/core/router/action/action_file_select_helper.dart';

void main() {
  group('Phase 4: fileSelect:// dir mode & LocalScriptDiscoveryHelper', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('dc_phase4_scan_');
      ActionFileSelectHelper.debugDirectoryPickerOverride = null;
      ActionFileSelectHelper.debugFilePickerOverride = null;
    });

    tearDown(() {
      ActionFileSelectHelper.debugDirectoryPickerOverride = null;
      ActionFileSelectHelper.debugFilePickerOverride = null;
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    testWidgets('fileSelect:// parses dir vs file mode and invokes matching native picker', (tester) async {
      final dirSpec = ActionFileSelectHelper.parseUrl('fileSelect://?type=dir&.js:MY_PATH');
      expect(dirSpec.isDirectoryMode, isTrue);
      expect(dirSpec.callbackJs, '.js:MY_PATH');

      final modeDirSpec = ActionFileSelectHelper.parseUrl('fileSelect://?mode=directory@js=log(input)#type=dir');
      expect(modeDirSpec.isDirectoryMode, isTrue);
      expect(modeDirSpec.callbackJs, 'log(input)');

      final fileSpec = ActionFileSelectHelper.parseUrl('fileSelect://.js:log(input)');
      expect(fileSpec.isDirectoryMode, isFalse);

      var dirPickerCalls = 0;
      var filePickerCalls = 0;
      ActionFileSelectHelper.debugDirectoryPickerOverride = () async {
        dirPickerCalls++;
        return r'D:\Movies\Anime';
      };
      ActionFileSelectHelper.debugFilePickerOverride = () async {
        filePickerCalls++;
        return r'D:\Movies\demo.mp4';
      };

      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      final pickedDir = await ActionFileSelectHelper.pickPath(capturedContext, dirSpec);
      final pickedFile = await ActionFileSelectHelper.pickPath(capturedContext, fileSpec);
      expect(pickedDir, 'D:/Movies/Anime');
      expect(pickedFile, 'D:/Movies/demo.mp4');
      expect(dirPickerCalls, 1);
      expect(filePickerCalls, 1);
    });

    test('LocalScriptDiscoveryHelper recursively finds scripts while pruning ignored dirs & deep trees', () {
      // Nested scripts across depth 1..5
      File(p.join(tempRoot.path, 'top.py')).writeAsStringSync('# top');
      final sub1 = Directory(p.join(tempRoot.path, 'level1', 'level2'))..createSync(recursive: true);
      File(p.join(sub1.path, 'box.json')).writeAsStringSync('{"title":"t"}');
      File(p.join(sub1.path, 'plugin.hiker')).writeAsStringSync('{}');
      File(p.join(sub1.path, 'worker.js')).writeAsStringSync('// js');
      File(p.join(sub1.path, 'readme.md')).writeAsStringSync('# skip ext');

      // Depth 5 (should be excluded when maxDepth=4)
      final deepDir = Directory(p.join(tempRoot.path, 'd1', 'd2', 'd3', 'd4', 'd5'))..createSync(recursive: true);
      File(p.join(deepDir.path, 'too_deep.py')).writeAsStringSync('# deep');

      // High-noise dirs (must be pruned)
      for (final ignored in ['.git', 'node_modules', '__pycache__']) {
        final ignoredDir = Directory(p.join(tempRoot.path, ignored))..createSync(recursive: true);
        File(p.join(ignoredDir.path, 'noise.py')).writeAsStringSync('# noise');
      }

      final res = LocalScriptDiscoveryHelper.discover(tempRoot.path, maxDepth: 4);
      final rels = res.items.map((e) => e.relativePath).toList();
      expect(rels, containsAll(['top.py', 'level1/level2/box.json', 'level1/level2/plugin.hiker', 'level1/level2/worker.js']));
      expect(rels, isNot(contains('level1/level2/readme.md')));
      expect(rels.any((r) => r.contains('.git/') || r.contains('node_modules/') || r.contains('__pycache__/')), isFalse);
      expect(rels.any((r) => r.endsWith('too_deep.py')), isFalse);

      final jsonItem = res.items.firstWhere((e) => e.name == 'box.json');
      final pyItem = res.items.firstWhere((e) => e.name == 'top.py');
      expect(jsonItem.isImportableRuleFile, isTrue);
      expect(pyItem.isImportableRuleFile, isFalse);

      // maxEntries cap marks truncated=true
      final capped = LocalScriptDiscoveryHelper.discover(tempRoot.path, maxEntries: 2);
      expect(capped.items.length, 2);
      expect(capped.truncated, isTrue);
    });
  });
}
