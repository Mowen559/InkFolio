import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/rule_item.dart';
import 'hiker_image.dart';
import 'immersive_hero_layout.dart';
import 'tv_focusable_card.dart';
import 'tv_focus_navigation.dart';
import 'tv_focus_memory.dart';
import 'tv_focus_reveal.dart';

/// 画面与真实动作分离，舞台外壳不参与遍历，缩略图确认后才切换。
class TvHeroCarousel extends StatefulWidget {
  final List<RuleItem> slides;
  final int index;
  final ValueChanged<int> onSelect;
  final ValueChanged<RuleItem> onActivate;
  final FocusNode? focusNode;
  final VoidCallback? onLongPress;
  final double height, topSafePadding;
  final List<ImmersiveNavItem> navItems;
  final ValueChanged<ImmersiveNavItem>? onNav;
  const TvHeroCarousel(
      {super.key,
      required this.slides,
      required this.index,
      required this.onSelect,
      required this.onActivate,
      this.focusNode,
      this.onLongPress,
      required this.height,
      this.topSafePadding = 0,
      this.navItems = const [],
      this.onNav});
  @override
  State<TvHeroCarousel> createState() => _TvHeroCarouselState();
}

class _TvHeroCarouselState extends State<TvHeroCarousel> {
  final _group = FocusNode(canRequestFocus: false, skipTraversal: true);
  final _internalPlay = FocusNode(debugLabel: 'hero-play');
  final _thumbs = <FocusNode>[];
  Timer? _timer;
  bool _hovered = false;
  FocusNode get _play => widget.focusNode ?? _internalPlay;
  @override
  void initState() {
    super.initState();
    _sync();
    _restart();
  }

  @override
  void didUpdateWidget(covariant TvHeroCarousel old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    while (_thumbs.length < widget.slides.length) {
      _thumbs.add(FocusNode(debugLabel: 'hero-thumb-${_thumbs.length}'));
    }
    while (_thumbs.length > widget.slides.length) {
      _thumbs.removeLast().dispose();
    }
  }

  void _restart() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted ||
          _group.hasFocus ||
          _hovered ||
          !_play.canRequestFocus ||
          ModalRoute.of(context)?.isCurrent == false ||
          widget.slides.length < 2) return;
      widget.onSelect((widget.index + 1) % widget.slides.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _group.dispose();
    _internalPlay.dispose();
    for (final node in _thumbs) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event, int? index) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      if (index != null) {
        final next = index + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
        if (next >= 0 && next < _thumbs.length) {
          TvFocusReveal.request(_thumbs[next]);
          return KeyEventResult.handled;
        }
      }
      return TvDirectionalTraversalPolicy.move(node, event);
    }
    if (key == LogicalKeyboardKey.arrowDown && index == null && _thumbs.length > 1) {
      TvFocusReveal.request(_thumbs[widget.index]);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && index != null) {
      TvFocusReveal.request(_play);
      return KeyEventResult.handled;
    }
    return TvDirectionalTraversalPolicy.move(node, event);
  }

  Widget _dock() => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.all(8),
      child: Row(children: [
        for (var i = 0; i < widget.slides.length; i++)
          Padding(
              padding: const EdgeInsets.only(right: 20),
              child: TvFocusable(
                  focusNode: _thumbs[i],
                  scaleMultiplier: 1,
                  onTap: () {
                    widget.onSelect(i);
                    _restart();
                  },
                  onCustomKeyEvent: (node, event) => _key(node, event, i),
                  child: SizedBox(
                      width: 132,
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                                height: 66,
                                child: Stack(fit: StackFit.expand, children: [
                                  ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: HikerImage(imageUrl: widget.slides[i].img, fit: BoxFit.cover)),
                                  if (widget.index == i)
                                    const Align(
                                        alignment: Alignment.topRight,
                                        child: Icon(Icons.check_circle, color: Colors.amberAccent, size: 22)),
                                ])),
                            const SizedBox(height: 6),
                            Text(widget.slides[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 14)),
                          ]))))
      ]));
  @override
  Widget build(BuildContext context) {
    final item = widget.slides[widget.index.clamp(0, widget.slides.length - 1)];
    return TvFocusItem(
        id: TvFocusMemoryScope.itemId(widget.slides.first),
        child: Focus(
            focusNode: _group,
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (_) => _restart(),
            child: MouseRegion(
                onEnter: (_) {
                  _hovered = true;
                  _restart();
                },
                onExit: (_) {
                  _hovered = false;
                  _restart();
                },
                child: SizedBox(
                    height: math.max(
                        widget.height, widget.topSafePadding + 210 + 120 * MediaQuery.textScalerOf(context).scale(1)),
                    child: Stack(fit: StackFit.expand, children: [
                      IgnorePointer(child: HikerImage(imageUrl: item.img, fit: BoxFit.cover)),
                      const IgnorePointer(
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                      colors: [Colors.black87, Colors.black38, Colors.transparent],
                                      begin: Alignment.centerLeft,
                                      end: Alignment.centerRight)))),
                      Padding(
                          padding: EdgeInsets.fromLTRB(30, widget.topSafePadding + 20, 30, 12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            if (widget.navItems.isNotEmpty)
                              SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  clipBehavior: Clip.none,
                                  child: Row(children: [
                                    for (final nav in widget.navItems)
                                      Padding(
                                          padding: const EdgeInsets.only(right: 20),
                                          child: TvFocusable(
                                              onTap: widget.onNav == null ? null : () => widget.onNav!(nav),
                                              scaleMultiplier: 1,
                                              child: Padding(
                                                  padding: const EdgeInsets.all(8),
                                                  child: Text(nav.label,
                                                      style: const TextStyle(color: Colors.white, fontSize: 16)))))
                                  ])),
                            const Spacer(),
                            Text(item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 30, color: Colors.white, fontWeight: FontWeight.w700)),
                            if ((item.desc ?? '').isNotEmpty)
                              Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(item.desc!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 17, color: Colors.white70))),
                            const SizedBox(height: 18),
                            TvFocusable(
                                focusNode: _play,
                                scaleMultiplier: 1,
                                focusBorderColor: Colors.white,
                                onCustomKeyEvent: (node, event) => _key(node, event, null),
                                onTap: () => widget.onActivate(item),
                                onLongPress: widget.onLongPress,
                                child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                    decoration: BoxDecoration(
                                        color: Theme.of(context).colorScheme.primaryContainer,
                                        borderRadius: BorderRadius.circular(10)),
                                    child: Text('查看详情',
                                        style: TextStyle(
                                            fontSize: 20, color: Theme.of(context).colorScheme.onPrimaryContainer)))),
                            const SizedBox(height: 18),
                            if (widget.slides.length > 1) _dock(),
                          ])),
                    ])))));
  }
}
