import 'package:flutter/material.dart';
import '../../domain/models/rule_item.dart';
import 'hiker_image.dart';
import 'hero_focus_controls.dart';
import 'tv_focusable_card.dart';

/// Same desktop artwork, with separate focus and selection indicators.
class HeroThumbnailDock extends StatelessWidget {
  final List<RuleItem> slides;
  final int selected;
  final bool immersive, wide;
  final double availableWidth;
  final HeroFocusControls controls;
  final ValueChanged<int> onSelect;
  const HeroThumbnailDock(
      {super.key,
      required this.slides,
      required this.selected,
      required this.immersive,
      required this.wide,
      required this.availableWidth,
      required this.controls,
      required this.onSelect});
  @override
  Widget build(BuildContext context) => Positioned(
      right: wide ? 22 : 14,
      bottom: wide ? 22 : 12,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxWidth: (availableWidth * .44).clamp(200.0, 440.0),
            maxHeight: wide
                ? (immersive
                    ? 121 + 14 * MediaQuery.textScalerOf(context).scale(1)
                    : 84)
                : 40),
        child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.all(4),
            child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: List.generate(
                    slides.length,
                    (i) => Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: TvFocusable(
                            focusNode: controls.thumbs[i],
                            scaleMultiplier: 1,
                            focusBorderColor: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            onCustomKeyEvent: (n, e) =>
                                controls.thumbKey(n, e, i),
                            onTap: () => onSelect(i),
                            child: wide
                                ? _card(i)
                                : SizedBox(
                                    width: 32,
                                    height: 28,
                                    child: Center(
                                        child: Container(
                                            width: i == selected ? 16 : 6,
                                            height: 5,
                                            decoration: BoxDecoration(
                                                color: i == selected
                                                    ? Colors.white
                                                    : Colors.white38,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        3)))))))))),
      ));
  Widget _card(int i) {
    final active = i == selected;
    final w = immersive ? (active ? 78.0 : 70.0) : (active ? 92.0 : 76.0);
    final h = immersive ? (active ? 104.0 : 94.0) : (active ? 64.0 : 56.0);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: w,
          height: h,
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: active ? Colors.white70 : Colors.white24,
                  width: active ? 2 : 1)),
          clipBehavior: Clip.antiAlias,
          child: Stack(fit: StackFit.expand, children: [
            HikerImage(imageUrl: slides[i].img, fit: BoxFit.cover),
            if (!active) const ColoredBox(color: Colors.black26),
            if (active)
              const Align(
                  alignment: Alignment.topRight,
                  child:
                      Icon(Icons.check_circle, color: Colors.white, size: 18)),
          ])),
      if (immersive) ...[
        const SizedBox(height: 5),
        SizedBox(
            width: w,
            child: Text(
                slides[i].title.isNotEmpty ? slides[i].title : '推荐 ${i + 1}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? Colors.white : Colors.white70)))
      ],
    ]);
  }
}
