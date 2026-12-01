import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rich_text.dart';

void main() {
  testWidgets('浅色模式下白色/浅灰/高透明浅色富文本标签应自动压暗保证可读性，深色模式下纯黑文字应提亮', (tester) async {
    Color? lightWhiteColor;
    Color? lightGrayColor;
    Color? lightLowAlphaColor;
    Color? lightBlueColor;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Builder(
          builder: (ctx) {
            final b = Theme.of(ctx).brightness;
            const base = TextStyle(color: Color(0xFF4B5563), fontSize: 12.5);
            final span = HikerRichText.parseSpans(
              '<font color="#FFFFFF">白字</font><font color="#CCCCCC">浅灰</font><font color="rgba(0,0,0,0.15)">高透明</font><font color="#1E90FF">正常蓝</font>',
              base,
              brightness: b,
            ) as TextSpan;
            lightWhiteColor = (span.children![0] as TextSpan).style?.color;
            lightGrayColor = (span.children![1] as TextSpan).style?.color;
            lightLowAlphaColor = (span.children![2] as TextSpan).style?.color;
            lightBlueColor = (span.children![3] as TextSpan).style?.color;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(lightWhiteColor!.computeLuminance(), lessThan(0.25));
    expect(lightGrayColor!.computeLuminance(), lessThan(0.25));
    expect(lightLowAlphaColor!.computeLuminance(), lessThan(0.25));
    expect(lightBlueColor, const Color(0xFF1E90FF));

    Color? darkAdaptedColor;
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: ThemeData.dark(),
        home: Builder(
          builder: (ctx) {
            final span = HikerRichText.parseSpans(
              '<font color="#000000">暗色文字</font>',
              const TextStyle(color: Color(0xFFD1D5DB), fontSize: 12.5),
              brightness: Theme.of(ctx).brightness,
            ) as TextSpan;
            darkAdaptedColor = (span.children!.first as TextSpan).style?.color;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(darkAdaptedColor, isNotNull);
    expect(darkAdaptedColor!.computeLuminance(), greaterThan(0.25));
  });
}
