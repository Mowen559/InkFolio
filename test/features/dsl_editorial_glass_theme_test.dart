import 'package:deepcloud_mobile/core/config/appearance_config_service.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_editorial_theme_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('DslEditorialThemeScope 继承宿主主题与主色并在开启液态玻璃时渲染 BackdropFilter', (tester) async {
    final appearance = AppearanceConfigService.instance;
    final prevGlass = appearance.liquidGlassEnabled;
    appearance.debugVarWriterOverride = (_, __) async {};
    await appearance.setLiquidGlassEnabled(false);

    const customAccent = Color(0xFF10B981);
    const customBg = Color(0xFF0F172A);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: customBg,
          colorScheme: const ColorScheme.dark(primary: customAccent),
        ),
        home: const Scaffold(
          body: DslEditorialThemeScope(
            surfaceMode: 'auto',
            enabled: true,
            child: DslGlassSurface(
              child: Text('影客测试卡片'),
            ),
          ),
        ),
      ),
    );

    final ctx = tester.element(find.text('影客测试卡片'));
    expect(Theme.of(ctx).colorScheme.primary, customAccent);
    expect(Theme.of(ctx).scaffoldBackgroundColor, customBg);
    expect(find.byType(BackdropFilter), findsNothing);

    await appearance.setLiquidGlassEnabled(true);
    await tester.pump();

    expect(find.byType(BackdropFilter), findsOneWidget);

    await appearance.setLiquidGlassEnabled(prevGlass);
    appearance.debugVarWriterOverride = null;
  });
}
