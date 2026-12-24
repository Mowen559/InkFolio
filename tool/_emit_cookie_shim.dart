import 'dart:io';
import 'package:deepcloud_mobile/core/engine/shims/cookie_fetch_shim.dart';

void main() {
  final code = HikerCookieFetchShim.build();
  File('../_cookie_shim.js').writeAsStringSync(code);
  stdout.writeln('bytes=${code.length}');
}
