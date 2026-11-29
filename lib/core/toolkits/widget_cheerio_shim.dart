/// Forward / CapyPlayer Widget 运行时内嵌 `cheerio` / `Widget.html.load` 轻量 DOM 引擎
///
/// 彻底摆脱移动端/桌面端原生 DOM 依赖差异，直接在 QuickJS 沙箱内支持链式 `$('sel').find(...).each/map/text/attr/eq`。
class WidgetCheerioShim {
  WidgetCheerioShim._();

  static const String jsSource = r'''
(function(global) {
  var VOID_TAGS = {area:1,base:1,br:1,col:1,embed:1,hr:1,img:1,input:1,link:1,meta:1,param:1,source:1,track:1,wbr:1};
  function decodeEntities(s) {
    return String(s || '').replace(/&amp;/g,'&').replace(/&lt;/g,'<').replace(/&gt;/g,'>')
      .replace(/&quot;/g,'"').replace(/&#39;/g,"'").replace(/&nbsp;/g,' ')
      .replace(/&#(\d+);/g, function(_,n){return String.fromCharCode(Number(n));});
  }
  function parseAttrs(str) {
    var attrs = {}, re = /([a-zA-Z0-9_:\-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>/]+)))?/g, m;
    while ((m = re.exec(str)) !== null) {
      attrs[m[1].toLowerCase()] = decodeEntities(m[2] !== undefined ? m[2] : (m[3] !== undefined ? m[3] : (m[4] !== undefined ? m[4] : '')));
    }
    return attrs;
  }
  function parseHtml(html) {
    var root = { tag: '#root', attrs: {}, children: [], parent: null, text: '' };
    var stack = [root];
    var re = /<!--[\s\S]*?-->|<(\/)?([a-zA-Z0-9:_-]+)([^>]*)>|([^<]+)/g, m;
    while ((m = re.exec(String(html || ''))) !== null) {
      var cur = stack[stack.length - 1];
      if (m[4] !== undefined) {
        cur.children.push({ tag: '#text', text: decodeEntities(m[4]), attrs: {}, children: [], parent: cur });
      } else if (m[2]) {
        var tag = m[2].toLowerCase(), isClose = !!m[1];
        if (isClose) {
          for (var i = stack.length - 1; i > 0; i--) {
            if (stack[i].tag === tag) { stack.length = i; break; }
          }
        } else {
          var selfClose = VOID_TAGS[tag] || /\/\s*$/.test(m[3] || '');
          var node = { tag: tag, attrs: parseAttrs(m[3] || ''), children: [], parent: cur, text: '' };
          cur.children.push(node);
          if (!selfClose && tag !== 'script' && tag !== 'style') stack.push(node);
          else if ((tag === 'script' || tag === 'style') && !selfClose) {
            var closeRe = new RegExp('<\\/' + tag + '\\s*>', 'i');
            var rest = String(html).slice(re.lastIndex), cm = closeRe.exec(rest);
            if (cm) {
              node.children.push({ tag: '#text', text: rest.slice(0, cm.index), attrs: {}, children: [], parent: node });
              re.lastIndex += cm.index + cm[0].length;
            }
          }
        }
      }
    }
    return root;
  }
  function textOf(node) {
    if (!node) return '';
    if (node.tag === '#text') return node.text || '';
    var out = '';
    for (var i = 0; i < node.children.length; i++) out += textOf(node.children[i]);
    return out;
  }
  function innerHtmlOf(node) {
    if (!node) return '';
    if (node.tag === '#text') return node.text || '';
    return node.children.map(function(c) {
      if (c.tag === '#text') return c.text || '';
      var attrStr = Object.keys(c.attrs).map(function(k){ return ' ' + k + '="' + c.attrs[k] + '"'; }).join('');
      return '<' + c.tag + attrStr + '>' + innerHtmlOf(c) + '</' + c.tag + '>';
    }).join('');
  }
  function matchSimple(node, sel) {
    if (!node || node.tag === '#text' || node.tag === '#root') return false;
    sel = sel.trim();
    if (!sel || sel === '*') return true;
    var s = sel.replace(/:(first|last)-child|:first|:last|:eq\(\d+\)/g, '');
    var parts = s.match(/#[a-zA-Z0-9_-]+|\.[a-zA-Z0-9_-]+|\[[^\]]+\]|[a-zA-Z0-9_*-]+/g) || [];
    for (var i = 0; i < parts.length; i++) {
      var p = parts[i];
      if (p === '*') continue;
      if (p[0] === '#') { if (node.attrs.id !== p.slice(1)) return false; }
      else if (p[0] === '.') {
        var cls = (' ' + (node.attrs['class'] || '') + ' ');
        if (cls.indexOf(' ' + p.slice(1) + ' ') < 0) return false;
      } else if (p[0] === '[') {
        var am = /^\[([a-zA-Z0-9_-]+)(?:([*^$~|]?=)(?:"([^"]*)"|'([^']*)'|([^\]]*)))?\]$/.exec(p);
        if (!am) return false;
        var val = node.attrs[am[1].toLowerCase()];
        if (val === undefined) return false;
        if (am[2]) {
          var target = am[3] !== undefined ? am[3] : (am[4] !== undefined ? am[4] : (am[5] || ''));
          if (am[2] === '=' && val !== target) return false;
          if (am[2] === '*=' && val.indexOf(target) < 0) return false;
          if (am[2] === '^=' && val.indexOf(target) !== 0) return false;
          if (am[2] === '$=' && val.slice(-target.length) !== target) return false;
        }
      } else if (node.tag !== p.toLowerCase()) return false;
    }
    return true;
  }
  function matchChain(node, tokens) {
    if (!tokens.length || !matchSimple(node, tokens[tokens.length - 1])) return false;
    var idx = tokens.length - 2, cur = node;
    while (idx >= 0) {
      var tok = tokens[idx];
      if (tok === '>') {
        idx--;
        cur = cur.parent;
        if (!cur || !matchSimple(cur, tokens[idx])) return false;
        idx--;
      } else {
        var found = false, p = cur.parent;
        while (p && p.tag !== '#root') {
          if (matchSimple(p, tok)) { found = true; cur = p; break; }
          p = p.parent;
        }
        if (!found) return false;
        idx--;
      }
    }
    return true;
  }
  function collectDescendants(node, out) {
    for (var i = 0; i < node.children.length; i++) {
      var c = node.children[i];
      if (c.tag !== '#text') { out.push(c); collectDescendants(c, out); }
    }
  }
  function queryNodes(roots, selector) {
    var groups = String(selector || '').split(','), seen = [], res = [];
    for (var g = 0; g < groups.length; g++) {
      var raw = groups[g].trim();
      if (!raw) continue;
      var tokens = raw.replace(/\s*>\s*/g, ' > ').split(/\s+/).filter(Boolean);
      var pool = [];
      for (var r = 0; r < roots.length; r++) collectDescendants(roots[r], pool);
      var matched = pool.filter(function(n) { return matchChain(n, tokens); });
      var eqM = /:eq\((\d+)\)/.exec(raw);
      if (eqM) matched = matched[Number(eqM[1])] ? [matched[Number(eqM[1])]] : [];
      else if (/:first\b/.test(raw) && !/:first-child/.test(raw)) matched = matched.slice(0, 1);
      else if (/:last\b/.test(raw) && !/:last-child/.test(raw)) matched = matched.length ? [matched[matched.length - 1]] : [];
      for (var k = 0; k < matched.length; k++) {
        if (seen.indexOf(matched[k]) < 0) { seen.push(matched[k]); res.push(matched[k]); }
      }
    }
    return res;
  }
  function createWrapper(nodes, wrapFn) {
    var arr = Array.isArray(nodes) ? nodes : (nodes ? [nodes] : []);
    var w = { length: arr.length };
    for (var i = 0; i < arr.length; i++) w[i] = arr[i];
    w.find = function(sel) { return wrapFn(queryNodes(arr, sel)); };
    w.children = function(sel) {
      var ch = [];
      arr.forEach(function(n) { n.children.forEach(function(c) { if (c.tag !== '#text' && (!sel || matchSimple(c, sel))) ch.push(c); }); });
      return wrapFn(ch);
    };
    w.parent = function() { return wrapFn(arr.map(function(n){return n.parent;}).filter(Boolean)); };
    w.first = function() { return wrapFn(arr.length ? [arr[0]] : []); };
    w.last = function() { return wrapFn(arr.length ? [arr[arr.length - 1]] : []); };
    w.eq = function(idx) { return wrapFn(arr[idx] ? [arr[idx]] : []); };
    w.get = function(idx) { return idx === undefined ? arr.slice() : arr[idx]; };
    w.toArray = function() { return arr.slice(); };
    w.text = function() { return arr.map(textOf).join(''); };
    w.html = function() { return arr.length ? innerHtmlOf(arr[0]) : ''; };
    w.attr = function(k, v) { if (!arr.length) return undefined; if (v === undefined) return arr[0].attrs[String(k).toLowerCase()]; arr.forEach(function(n){ n.attrs[String(k).toLowerCase()] = String(v); }); return w; };
    w.data = function(k) { return w.attr('data-' + k); };
    w.hasClass = function(c) { return arr.length ? (' ' + (arr[0].attrs['class'] || '') + ' ').indexOf(' ' + c + ' ') >= 0 : false; };
    w.each = function(fn) { for (var i = 0; i < arr.length; i++) { if (fn.call(arr[i], i, arr[i]) === false) break; } return w; };
    w.map = function(fn) { var res = []; for (var i = 0; i < arr.length; i++) res.push(fn.call(arr[i], i, arr[i])); return { get: function(){return res;}, toArray: function(){return res;} }; };
    w.filter = function(fnOrSel) {
      if (typeof fnOrSel === 'function') return wrapFn(arr.filter(function(n, i){ return fnOrSel.call(n, i, n); }));
      return wrapFn(arr.filter(function(n){ return matchSimple(n, fnOrSel); }));
    };
    return w;
  }
  function loadHtml(html) {
    var root = parseHtml(html);
    function $(sel) {
      if (!sel) return createWrapper([], $);
      if (typeof sel === 'string') {
        if (sel.trim().charAt(0) === '<') return createWrapper(parseHtml(sel).children, $);
        return createWrapper(queryNodes([root], sel), $);
      }
      if (Array.isArray(sel)) return createWrapper(sel, $);
      if (sel.tag) return createWrapper([sel], $);
      if (sel.length !== undefined && sel.get) return sel;
      return createWrapper([], $);
    }
    $.html = function() { return innerHtmlOf(root); };
    $.text = function() { return textOf(root); };
    $.root = function() { return createWrapper([root], $); };
    return $;
  }
  global.__createWidgetCheerio = function() { return { load: loadHtml }; };
  global.cheerio = global.cheerio || global.__createWidgetCheerio();
})(typeof globalThis !== 'undefined' ? globalThis : this);
''';
}
