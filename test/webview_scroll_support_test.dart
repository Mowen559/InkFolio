import 'dart:convert';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/webview_scroll_support.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/webview/hiker_x5_bridge_script.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_inline_player_host.dart';

const String _nodeDomHarness = r'''
const scriptSource = process.env.DC_DRAG_SCRIPT;
const listeners = {};
const styleNodes = {};
const rootClasses = new Set();

function makeEl(tag, opts = {}) {
  return {
    nodeType: 1,
    tagName: tag.toUpperCase(),
    scrollTop: opts.scrollTop || 0,
    scrollLeft: opts.scrollLeft || 0,
    scrollHeight: opts.scrollHeight || 1000,
    clientHeight: opts.clientHeight || 400,
    scrollWidth: opts.scrollWidth || 390,
    clientWidth: opts.clientWidth || 390,
    overflowY: opts.overflowY || 'visible',
    overflowX: opts.overflowX || 'visible',
    parentElement: opts.parentElement || null,
    lastBehavior: null,
    closest(sel) {
      if (opts.isTextInput && sel.includes('textarea')) return this;
      return this.parentElement ? this.parentElement.closest(sel) : null;
    },
    scrollBy(arg) {
      this.lastBehavior = arg.behavior;
      this.scrollLeft += arg.left || 0;
      this.scrollTop += arg.top || 0;
    },
  };
}

const docEl = makeEl('HTML', { scrollHeight: 2200, clientHeight: 800 });
docEl.classList = {
  add: (c) => rootClasses.add(c),
  remove: (c) => rootClasses.delete(c),
};
docEl.appendChild = (el) => { if (el.id) styleNodes[el.id] = el; };
const bodyEl = makeEl('BODY', { parentElement: docEl, scrollHeight: 2200, clientHeight: 800 });
const cardEl = makeEl('DIV', { parentElement: bodyEl });
const inputEl = makeEl('INPUT', { parentElement: cardEl, isTextInput: true });
const innerScrollEl = makeEl('DIV', {
  parentElement: bodyEl, overflowY: 'auto', scrollHeight: 900, clientHeight: 300,
});

let nowTs = 100;
global.performance = { now: () => nowTs };
global.requestAnimationFrame = () => 1;
global.cancelAnimationFrame = () => {};
global.document = {
  documentElement: docEl,
  body: bodyEl,
  head: docEl,
  scrollingElement: docEl,
  getElementById: (id) => styleNodes[id] || null,
  createElement: (tag) => ({ tagName: tag, id: '', textContent: '' }),
};
global.window = {
  document: global.document,
  getComputedStyle: (el) => ({ overflowY: el.overflowY, overflowX: el.overflowX }),
  getSelection: () => ({ removeAllRanges() {} }),
  addEventListener(type, fn) { (listeners[type] = listeners[type] || []).push(fn); },
};

new Function('window', 'document', 'performance', 'requestAnimationFrame', 'cancelAnimationFrame', scriptSource)(
  global.window, global.document, global.performance, global.requestAnimationFrame, global.cancelAnimationFrame
);

function emit(type, ev) {
  for (const fn of (listeners[type] || [])) fn(ev);
}

// 1. Drag vertically on card -> scrolls docEl instantly & suppresses post-drag click
emit('mousedown', { button: 0, clientX: 180, clientY: 500, target: cardEl });
nowTs += 16;
let prevented = false;
emit('mousemove', { buttons: 1, clientX: 180, clientY: 420, preventDefault() { prevented = true; } });
nowTs += 16;
emit('mouseup', { button: 0 });
let clickStopped = false;
emit('click', { preventDefault() { clickStopped = true; }, stopPropagation() {}, stopImmediatePropagation() {} });
const dragTop = docEl.scrollTop;
const dragBehavior = docEl.lastBehavior;
const styleInjected = !!(styleNodes.__dc_drag_scroll_style && styleNodes.__dc_drag_scroll_style.textContent.includes('scroll-behavior: auto'));

// 2. Normal click (< 6px) -> does not scroll or suppress click
emit('mousedown', { button: 0, clientX: 100, clientY: 100, target: cardEl });
emit('mousemove', { buttons: 1, clientX: 100, clientY: 102, preventDefault() {} });
emit('mouseup', { button: 0 });
let normalClickBlocked = false;
emit('click', { preventDefault() { normalClickBlocked = true; }, stopPropagation() {}, stopImmediatePropagation() {} });

// 3. Drag starting inside text input -> ignored
const beforeInputTop = docEl.scrollTop;
emit('mousedown', { button: 0, clientX: 120, clientY: 200, target: inputEl });
emit('mousemove', { buttons: 1, clientX: 120, clientY: 120, preventDefault() {} });
emit('mouseup', { button: 0 });
const afterInputTop = docEl.scrollTop;

// 4. Nested overflow-y: auto container -> scrolls innerScrollEl instead of docEl
emit('mousedown', { button: 0, clientX: 150, clientY: 260, target: innerScrollEl });
nowTs += 16;
emit('mousemove', { buttons: 1, clientX: 150, clientY: 180, preventDefault() {} });
emit('mouseup', { button: 0 });

console.log(JSON.stringify({
  prevented, dragTop, dragBehavior, clickStopped, styleInjected,
  normalClickBlocked, inputUnchanged: beforeInputTop === afterInputTop,
  innerScrollTop: innerScrollEl.scrollTop,
}));
''';

void main() {
  group('WebviewScrollSupport 手势分发与卡片判定', () {
    test('紧凑卡片高度阈值与 PlatformView 手势竞争集合精确区分', () {
      expect(WebviewScrollSupport.isCompactCardHeight(null), isFalse);
      expect(WebviewScrollSupport.isCompactCardHeight(220), isTrue);
      expect(WebviewScrollSupport.isCompactCardHeight(550), isTrue);
      expect(WebviewScrollSupport.isCompactCardHeight(551), isFalse);

      final standalone = WebviewScrollSupport.buildGestureRecognizers(isCompactCard: false);
      expect(standalone.length, 1);
      expect(standalone.first.type, EagerGestureRecognizer);
      expect(standalone.first.constructor(), isA<EagerGestureRecognizer>());

      final compact = WebviewScrollSupport.buildGestureRecognizers(isCompactCard: true);
      final types = compact.map((f) => f.type).toSet();
      expect(types, {HorizontalDragGestureRecognizer, TapGestureRecognizer});
      expect(types.contains(VerticalDragGestureRecognizer), isFalse);
      expect(types.contains(EagerGestureRecognizer), isFalse);
    });

    test('桌面端 UserScript 仅在非紧凑卡片模式下注入拖拽滚动支持', () {
      expect(
        WebviewScrollSupport.shouldInjectDesktopTouchDrag(isCompactCard: false, isDesktopOverride: true),
        isTrue,
      );
      expect(
        WebviewScrollSupport.shouldInjectDesktopTouchDrag(isCompactCard: true, isDesktopOverride: true),
        isFalse,
      );
      expect(
        WebviewScrollSupport.shouldInjectDesktopTouchDrag(isCompactCard: false, isDesktopOverride: false),
        isFalse,
      );

      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        final fullScripts = HikerX5BridgeScript.buildInitialUserScripts(
          rawUrl: 'https://example.com/tool',
          isCompactCard: false,
        );
        final cardScripts = HikerX5BridgeScript.buildInitialUserScripts(
          rawUrl: 'https://example.com/banner',
          isCompactCard: true,
        );
        expect(fullScripts.any((s) => s.source.contains('__dcTouchDragInstalled')), isTrue);
        expect(cardScripts.any((s) => s.source.contains('__dcTouchDragInstalled')), isFalse);
      }
    });
  });

  group('HomeInlinePlayerHost 独立全屏 WebView 视口识别', () {
    final dummyRule = HikerRule(id: 'r_test', title: '测试工具', url: 'hiker://empty');

    test('识别单条目及 100%&&float 悬浮网页并排除混排视频流', () {
      final singleFloatItems = [
        RuleItem(
          title: '本地包工具',
          url: 'https://example.com/pack/',
          desc: '100%&&float',
          colType: ArticleColType.x5WebviewSingle,
        ),
      ];
      final frame = PageFrame(
        sessionId: 's1',
        rule: dummyRule,
        targetUrl: 'hiker://empty',
        pageTitle: '测试工具',
        items: singleFloatItems,
      );
      expect(HomeInlinePlayerHost.isFullscreenWebviewFrame(frame, singleFloatItems), isTrue);

      final floatWithBlank = [
        RuleItem(title: '', colType: ArticleColType.blankBlock),
        singleFloatItems.first,
      ];
      expect(HomeInlinePlayerHost.isFullscreenWebviewFrame(frame, floatWithBlank), isTrue);

      final mixedFeed = [
        RuleItem(
          title: '轮播横幅',
          url: 'https://example.com/banner',
          desc: '220&&list',
          colType: ArticleColType.x5WebviewSingle,
        ),
        RuleItem(title: '内容卡片', url: 'https://example.com/1', colType: ArticleColType.movie3),
      ];
      expect(HomeInlinePlayerHost.isFullscreenWebviewFrame(frame, mixedFeed), isFalse);
    });
  });

  test('desktopTouchDragScript 支持即时滚动、防误触拦截、输入框豁免与内嵌滚动容器优先', () async {
    final res = await Process.run(
      'node',
      ['-e', _nodeDomHarness],
      environment: {'DC_DRAG_SCRIPT': WebviewScrollSupport.desktopTouchDragScript},
    );
    expect(res.exitCode, 0, reason: 'Node harness failed: ${res.stderr}');
    final payload = jsonDecode((res.stdout as String).trim()) as Map<String, dynamic>;
    expect(payload['prevented'], isTrue);
    expect(payload['dragTop'], 80);
    expect(payload['dragBehavior'], 'instant');
    expect(payload['clickStopped'], isTrue);
    expect(payload['styleInjected'], isTrue);
    expect(payload['normalClickBlocked'], isFalse);
    expect(payload['inputUnchanged'], isTrue);
    expect(payload['innerScrollTop'], 80);
  });

  test('desktopTouchDragScript 在 overflow:hidden 全屏应用页及 .btn/[onclick] 控件上不拦截点击', () async {
    const fixedAppHarness = r'''
const scriptSource = process.env.DC_DRAG_SCRIPT;
const listeners = {};
const styleNodes = {};

function makeEl(tag, opts = {}) {
  return {
    nodeType: 1,
    tagName: tag.toUpperCase(),
    scrollTop: 0,
    scrollLeft: 0,
    scrollHeight: opts.scrollHeight || 720,
    clientHeight: opts.clientHeight || 720,
    scrollWidth: opts.scrollWidth || 1280,
    clientWidth: opts.clientWidth || 1280,
    overflowY: opts.overflowY || 'hidden',
    overflowX: opts.overflowX || 'hidden',
    parentElement: opts.parentElement || null,
    closest(sel) {
      if (opts.isBtn && sel.includes('.btn')) return this;
      return this.parentElement ? this.parentElement.closest(sel) : null;
    },
    scrollBy() {},
  };
}

const docEl = makeEl('HTML', { overflowY: 'hidden', scrollHeight: 720, clientHeight: 720 });
docEl.classList = { add() {}, remove() {} };
const bodyEl = makeEl('BODY', { parentElement: docEl, overflowY: 'hidden', scrollHeight: 720, clientHeight: 720 });
const plainDiv = makeEl('DIV', { parentElement: bodyEl });
const btnDiv = makeEl('DIV', { parentElement: bodyEl, isBtn: true });

global.performance = { now: () => 100 };
global.requestAnimationFrame = () => 1;
global.cancelAnimationFrame = () => {};
global.document = {
  documentElement: docEl,
  body: bodyEl,
  head: docEl,
  scrollingElement: docEl,
  getElementById: (id) => styleNodes[id] || null,
  createElement: (tag) => ({ tagName: tag, id: '', textContent: '' }),
};
global.window = {
  document: global.document,
  getComputedStyle: (el) => ({ overflowY: el.overflowY, overflowX: el.overflowX }),
  getSelection: () => ({ removeAllRanges() {} }),
  addEventListener(type, fn) { (listeners[type] = listeners[type] || []).push(fn); },
};

new Function('window', 'document', 'performance', 'requestAnimationFrame', 'cancelAnimationFrame', scriptSource)(
  global.window, global.document, global.performance, global.requestAnimationFrame, global.cancelAnimationFrame
);

function emit(type, ev) {
  for (const fn of (listeners[type] || [])) fn(ev);
}

// 1. 即使在非按钮 div 上按下并移动 >= 6px，因页面 overflow:hidden 不可滚动，不得拦截 click
emit('mousedown', { button: 0, clientX: 200, clientY: 200, target: plainDiv });
emit('mousemove', { buttons: 1, clientX: 200, clientY: 160, preventDefault() {} });
emit('mouseup', { button: 0 });
let plainClickBlocked = false;
emit('click', { preventDefault() { plainClickBlocked = true; }, stopPropagation() {}, stopImmediatePropagation() {} });

// 2. 在 .btn 控件上按下并移动 >= 6px，同样不得拦截 click
emit('mousedown', { button: 0, clientX: 300, clientY: 300, target: btnDiv });
emit('mousemove', { buttons: 1, clientX: 320, clientY: 320, preventDefault() {} });
emit('mouseup', { button: 0 });
let btnClickBlocked = false;
emit('click', { preventDefault() { btnClickBlocked = true; }, stopPropagation() {}, stopImmediatePropagation() {} });

console.log(JSON.stringify({ plainClickBlocked, btnClickBlocked }));
''';
    final res = await Process.run(
      'node',
      ['-e', fixedAppHarness],
      environment: {'DC_DRAG_SCRIPT': WebviewScrollSupport.desktopTouchDragScript},
    );
    expect(res.exitCode, 0, reason: 'Node harness failed: ${res.stderr}');
    final data = jsonDecode((res.stdout as String).trim()) as Map<String, dynamic>;
    expect(data['plainClickBlocked'], isFalse);
    expect(data['btnClickBlocked'], isFalse);
  });
}
