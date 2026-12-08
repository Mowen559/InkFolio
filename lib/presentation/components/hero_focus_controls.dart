import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'tv_focus_navigation.dart';
import 'tv_focus_reveal.dart';

/// Nodes belong to this carousel instance. An external play node stays owned by its caller.
class HeroFocusControls {
  final group = FocusNode(skipTraversal: true, canRequestFocus: false);
  final _play = FocusNode(debugLabel: 'desktop-hero-play');
  final thumbs = <FocusNode>[], nav = <FocusNode>[];
  FocusNode? externalPlay;
  FocusNode get play => externalPlay ?? _play;
  bool sync(FocusNode? external, int slides, int channels) {
    final removed =
        thumbs.skip(slides > 1 ? slides : 0).any((n) => n.hasFocus) ||
            nav.skip(channels).any((n) => n.hasFocus) ||
            (externalPlay != external && play.hasFocus);
    externalPlay = external;
    _resize(thumbs, slides > 1 ? slides : 0, 'thumb');
    _resize(nav, channels, 'nav');
    return removed;
  }

  void _resize(List<FocusNode> nodes, int count, String label) {
    while (nodes.length < count) {
      nodes.add(FocusNode(debugLabel: 'desktop-hero-$label-${nodes.length}'));
    }
    while (nodes.length > count) {
      nodes.removeLast().dispose();
    }
  }

  FocusNode entry(TraversalDirection direction, int selected) =>
      direction == TraversalDirection.up && thumbs.isNotEmpty
          ? thumbs[selected.clamp(0, thumbs.length - 1)]
          : play;
  KeyEventResult playKey(
      FocusNode node, KeyEvent event, int selected, int channel) {
    final direction = TvFocusReveal.direction(event.logicalKey);
    if (!_directional(event, direction)) return KeyEventResult.ignored;
    if (direction == TraversalDirection.left) {
      if (nav.isNotEmpty) {
        TvFocusReveal.request(nav[channel.clamp(0, nav.length - 1)]);
      }
    } else if (direction == TraversalDirection.right ||
        direction == TraversalDirection.down && thumbs.isNotEmpty) {
      if (thumbs.isNotEmpty) {
        TvFocusReveal.request(thumbs[selected.clamp(0, thumbs.length - 1)]);
      }
    } else {
      return TvDirectionalTraversalPolicy.move(node, event, leaveRegion: true);
    }
    return KeyEventResult.handled;
  }

  KeyEventResult thumbKey(FocusNode node, KeyEvent event, int index) {
    final d = TvFocusReveal.direction(event.logicalKey);
    if (!_directional(event, d)) return KeyEventResult.ignored;
    if (d == TraversalDirection.left || d == TraversalDirection.right) {
      final next = index + (d == TraversalDirection.left ? -1 : 1);
      if (next >= 0 && next < thumbs.length) {
        TvFocusReveal.request(thumbs[next]);
      }
    } else if (d == TraversalDirection.up) {
      TvFocusReveal.request(play);
    } else {
      return TvDirectionalTraversalPolicy.move(node, event, leaveRegion: true);
    }
    return KeyEventResult.handled;
  }

  KeyEventResult navKey(FocusNode node, KeyEvent event, int index,
      {bool horizontal = false}) {
    final d = TvFocusReveal.direction(event.logicalKey);
    if (!_directional(event, d)) return KeyEventResult.ignored;
    if (horizontal) return _horizontalNavKey(node, event, index, d!);
    if (d == TraversalDirection.right ||
        d == TraversalDirection.down && index == nav.length - 1) {
      TvFocusReveal.request(play);
    } else if (d == TraversalDirection.up || d == TraversalDirection.down) {
      final next = index + (d == TraversalDirection.up ? -1 : 1);
      if (next < 0) {
        return TvDirectionalTraversalPolicy.move(node, event,
            leaveRegion: true);
      }
      TvFocusReveal.request(nav[next]);
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _horizontalNavKey(
      FocusNode node, KeyEvent event, int index, TraversalDirection d) {
    if (d == TraversalDirection.up) {
      return TvDirectionalTraversalPolicy.move(node, event, leaveRegion: true);
    }
    if (d == TraversalDirection.down) {
      TvFocusReveal.request(play);
      return KeyEventResult.handled;
    }
    final next = index + (d == TraversalDirection.left ? -1 : 1);
    if (next >= 0 && next < nav.length) TvFocusReveal.request(nav[next]);
    return KeyEventResult.handled;
  }

  bool _directional(KeyEvent event, TraversalDirection? direction) =>
      direction != null && (event is KeyDownEvent || event is KeyRepeatEvent);
  void dispose() {
    group.dispose();
    _play.dispose();
    for (final n in [...thumbs, ...nav]) {
      n.dispose();
    }
  }
}
