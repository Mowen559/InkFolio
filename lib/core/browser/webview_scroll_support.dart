import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

/// 中立 WebView 滚动与跨端手势分发支持工具
class WebviewScrollSupport {
  WebviewScrollSupport._();

  /// 紧凑内嵌卡片高度阈值（<= 550 视为列表内横幅/轮播卡片，纵向滚动交还外层列表）
  static const double compactCardMaxHeight = 550.0;

  static bool isCompactCardHeight(double? height) =>
      height != null && height <= compactCardMaxHeight;

  /// 构建 PlatformView 手势竞争集合：
  /// - 独立全屏/长网页：使用 [EagerGestureRecognizer] 确保原生 WebView 立即接管触控滚动与缩放
  /// - 列表内紧凑横幅卡片：仅接管横向滑动与点击，纵向滑动交还外层 Flutter 滚动容器
  static Set<Factory<OneSequenceGestureRecognizer>> buildGestureRecognizers({
    required bool isCompactCard,
  }) {
    if (isCompactCard) {
      return const <Factory<OneSequenceGestureRecognizer>>{
        Factory<HorizontalDragGestureRecognizer>(HorizontalDragGestureRecognizer.new),
        Factory<TapGestureRecognizer>(TapGestureRecognizer.new),
      };
    }
    return const <Factory<OneSequenceGestureRecognizer>>{
      Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new),
    };
  }

  /// 判断是否需要注入桌面端（含桌面手机/平板仿真器）鼠标按住拖拽滚动脚本
  static bool shouldInjectDesktopTouchDrag({
    required bool isCompactCard,
    bool? isDesktopOverride,
  }) {
    if (isCompactCard) return false;
    if (isDesktopOverride != null) return isDesktopOverride;
    if (kIsWeb) return false;
    return Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  }

  /// 桌面端模拟触控拖拽滚动脚本（规避 CSS scroll-behavior: smooth 卡死、保留输入框选区与拖拽后防误触）
  static const String desktopTouchDragScript = r'''
(function(window) {
  if (window.__dcTouchDragInstalled) return;
  window.__dcTouchDragInstalled = true;

  var EXCLUDE_SEL = 'input:not([type="checkbox"]):not([type="radio"]):not([type="button"]):not([type="submit"]):not([type="reset"]), textarea, select, option, video, audio, canvas, button, a[href], label, [onclick], [role="button"], [role="slider"], .btn, .tab, [class*="player"], [id*="player"], .dplayer, .art-video-player, [contenteditable="true"], [contenteditable=""], [data-no-drag-scroll], [draggable="true"]';
  var DRAG_CLASS = '__dc_dragging_scroll';
  var SLOP_PX = 6;
  var state = {
    active: false, dragging: false, startX: 0, startY: 0,
    lastX: 0, lastY: 0, lastTs: 0, vx: 0, vy: 0,
    target: null, scrollEl: null, rafId: 0, suppressClickUntil: 0
  };

  function ensureDragStyle() {
    if (document.getElementById('__dc_drag_scroll_style')) return;
    var st = document.createElement('style');
    st.id = '__dc_drag_scroll_style';
    st.textContent = '.' + DRAG_CLASS + ', .' + DRAG_CLASS + ' * { user-select: none !important; -webkit-user-select: none !important; scroll-behavior: auto !important; cursor: grabbing !important; }';
    (document.head || document.documentElement).appendChild(st);
  }

  function setDraggingClass(enabled) {
    var root = document.documentElement;
    if (!root) return;
    if (enabled) { ensureDragStyle(); root.classList.add(DRAG_CLASS); }
    else { root.classList.remove(DRAG_CLASS); }
  }

  function stopInertia() {
    if (state.rafId) { cancelAnimationFrame(state.rafId); state.rafId = 0; }
  }

  function canScrollAxis(el, vertical, delta) {
    var st = window.getComputedStyle(el);
    var ov = vertical ? st.overflowY : st.overflowX;
    if (ov !== 'auto' && ov !== 'scroll' && ov !== 'overlay') return false;
    var maxScroll = vertical ? (el.scrollHeight - el.clientHeight) : (el.scrollWidth - el.clientWidth);
    if (maxScroll <= 1) return false;
    var pos = vertical ? el.scrollTop : el.scrollLeft;
    return delta > 0 ? pos < maxScroll - 0.5 : pos > 0.5;
  }

  function canScrollRoot(el, vertical) {
    if (!el) return false;
    var st = window.getComputedStyle ? window.getComputedStyle(el) : null;
    var ov = st ? (vertical ? st.overflowY : st.overflowX) : 'visible';
    if (ov === 'hidden') return false;
    var maxScroll = vertical ? (el.scrollHeight - el.clientHeight) : (el.scrollWidth - el.clientWidth);
    return maxScroll > 1;
  }

  function resolveScrollTarget(startEl, dx, dy) {
    var vertical = Math.abs(dy) >= Math.abs(dx);
    var desired = vertical ? -dy : -dx;
    var node = (startEl && startEl.nodeType === 1) ? startEl : (startEl && startEl.parentElement);
    while (node && node !== document.documentElement) {
      if (canScrollAxis(node, vertical, desired)) return node;
      node = node.parentElement;
    }
    var root = document.scrollingElement || document.documentElement || document.body;
    return canScrollRoot(root, vertical) ? root : null;
  }

  function scrollInstant(el, dx, dy) {
    if (!el) return;
    try { el.scrollBy({ left: dx, top: dy, behavior: 'instant' }); }
    catch (_) { el.scrollLeft += dx; el.scrollTop += dy; }
  }

  function startInertia(el, initVx, initVy) {
    var vx = initVx, vy = initVy;
    function step() {
      vx *= 0.92; vy *= 0.92;
      if (Math.abs(vx) < 0.4 && Math.abs(vy) < 0.4) {
        state.rafId = 0; setDraggingClass(false); return;
      }
      scrollInstant(el, vx, vy);
      state.rafId = requestAnimationFrame(step);
    }
    if (Math.abs(vx) >= 1.2 || Math.abs(vy) >= 1.2) {
      state.rafId = requestAnimationFrame(step);
    } else {
      setDraggingClass(false);
    }
  }

  window.addEventListener('mousedown', function(e) {
    if (e.button !== 0 || e.defaultPrevented) return;
    if (e.target && typeof e.target.closest === 'function' && e.target.closest(EXCLUDE_SEL)) return;
    stopInertia();
    state.active = true; state.dragging = false;
    state.startX = state.lastX = e.clientX;
    state.startY = state.lastY = e.clientY;
    state.lastTs = performance.now();
    state.vx = 0; state.vy = 0;
    state.target = e.target; state.scrollEl = null;
  }, { passive: true, capture: true });

  window.addEventListener('mousemove', function(e) {
    if (!state.active) return;
    if (e.buttons !== undefined && (e.buttons & 1) === 0) {
      state.active = false; setDraggingClass(false); return;
    }
    var totalDx = e.clientX - state.startX, totalDy = e.clientY - state.startY;
    if (!state.dragging) {
      if (Math.hypot(totalDx, totalDy) < SLOP_PX) return;
      var targetScrollEl = resolveScrollTarget(state.target, totalDx, totalDy);
      if (!targetScrollEl) {
        state.active = false;
        return;
      }
      state.dragging = true;
      state.scrollEl = targetScrollEl;
      setDraggingClass(true);
      try { var sel = window.getSelection && window.getSelection(); if (sel && sel.removeAllRanges) sel.removeAllRanges(); } catch (_) {}
    }
    e.preventDefault();
    var now = performance.now();
    var dt = Math.max(8, Math.min(48, now - state.lastTs));
    var stepX = state.lastX - e.clientX, stepY = state.lastY - e.clientY;
    state.lastX = e.clientX; state.lastY = e.clientY; state.lastTs = now;
    state.vx = state.vx * 0.45 + (stepX / dt) * 16.0 * 0.55;
    state.vy = state.vy * 0.45 + (stepY / dt) * 16.0 * 0.55;
    scrollInstant(state.scrollEl, stepX, stepY);
  }, { passive: false, capture: true });

  function finishPointer() {
    if (!state.active) return;
    var wasDragging = state.dragging;
    var el = state.scrollEl;
    var stale = (performance.now() - state.lastTs) > 80;
    state.active = false; state.dragging = false; state.target = null; state.scrollEl = null;
    if (wasDragging) {
      state.suppressClickUntil = Date.now() + 320;
      startInertia(el, stale ? 0 : state.vx, stale ? 0 : state.vy);
    }
  }

  window.addEventListener('mouseup', finishPointer, { passive: true, capture: true });
  window.addEventListener('blur', finishPointer, { passive: true });
  window.addEventListener('click', function(e) {
    if (Date.now() < state.suppressClickUntil) {
      state.suppressClickUntil = 0;
      e.preventDefault();
      e.stopPropagation();
      e.stopImmediatePropagation();
    }
  }, true);
})(window);
''';
}
