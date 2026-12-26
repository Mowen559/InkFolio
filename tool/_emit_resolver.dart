import 'dart:io';
import 'package:deepcloud_mobile/core/engine/sandbox/module_loader/module_resolver_api_script.dart';

void main() {
  final code = ModuleResolverApiScript.build();
  File('../_resolver.js').writeAsStringSync(code);
  stdout.writeln('bytes=${code.length}');
}
