import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'hiker_electron_corpus.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = Platform.environment['HIKER_ELECTRON_DB'];
  test('execute the Electron development rule sample', () async {
    final results = await runElectronCorpus(source!, onResult: (result) async {
      print('HIKER_CORPUS ' + jsonEncode(result));
    });
    expect(results, hasLength(9));
  },
      skip: source == null ? 'Set HIKER_ELECTRON_DB' : false,
      timeout: const Timeout(Duration(minutes: 4)));
}
