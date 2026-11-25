import 'dart:convert';
import '../../../domain/models/rule.dart';

/// 聚阅母体模板规则与子页面热拔插脚本构建器
class JuyueTemplateHost {
  JuyueTemplateHost._();

  static String buildTemplatedFindRule(String code) =>
      r'js:$.require("hiker://page/template?rule=聚阅").home();';

  static String buildTemplatedSearchRule(String code) =>
      r'js:$.require("hiker://page/template?rule=聚阅").search();';

  static String buildTemplatedDetailRule(String code, String subType) =>
      'js:\$.require("hiker://page/template?rule=聚阅").detail("$subType");';

  static const String templatePageScript = r'''js:(function() {
  var g = globalThis;
  g.rc = g.rc || (typeof g.require === 'function' ? g.require : function(u, h) { return typeof g.fetchCache === 'function' ? g.fetchCache(u, h || 24) : ''; });
  g.dtfl = g.dtfl || function() { return '/* dtfl */'; };
  g.urla = g.urla || function(p, h) { return !p || /^https?:\/\//i.test(p) ? p : (h ? h.replace(/\/+$/, '') + '/' + p.replace(/^\/+/, '') : p); };
  g.color = g.color || function(t, c) { return '<font color="' + (c || '#59D2FA') + '">' + (t || '') + '</font>'; };
  g.smallR = g.smallR || function(t, c) { return '<small><font color="' + (c || '#999999') + '">' + (t || '') + '</font></small>'; };
  g.small = g.small || function(t, c) { return '<small><font color="' + (c || '#999999') + '">' + (t || '') + '</font></small>'; };
  g.strong = g.strong || function(t) { return '<strong>' + (t || '') + '</strong>'; };
  g.ss = g.ss || function(t, c) { return g.color(t, c); };
  g.toerji = g.toerji || function(u) { return u || ''; };
  g.updateJu = g.updateJu || function() {};
  g.classTop = g.classTop || function() {};
  g.gfd = g.gfd || function(u) { return u || ''; };
  g.getdTemp = g.getdTemp || function() { return ''; };
  g.safePath = g.safePath || function(p) { return p || ''; };
  g.sortArray = g.sortArray || function(arr) { return arr || []; };
  g.fetchPC = g.fetchPC || function(u, opt) { return typeof g.fetch === 'function' ? g.fetch(u, opt) : (typeof g.request === 'function' ? g.request(u, opt) : ''); };
  g.proxyPic = g.proxyPic || function(p) { return p || ''; };
  g.rulePage = g.rulePage || function() { return ''; };
  g.page = (typeof g.MY_PAGE !== 'undefined') ? g.MY_PAGE : 1;
  g.cpage = (typeof g.MY_PAGE !== 'undefined') ? g.MY_PAGE : 1;

  g.md5 = g.md5 || function(v) {
    try {
      if (typeof g.CryptoJS !== 'undefined' && g.CryptoJS.MD5) return g.CryptoJS.MD5(String(v != null ? v : '')).toString();
    } catch(_) {}
    return String(v != null ? v : '');
  };

  if (typeof g.storage0 === 'object' && g.storage0) {
    g.storage0.getMyVar = g.storage0.getMyVar || function(k, d) { return typeof g.getMyVar === 'function' ? g.getMyVar(k, d) : (g.getItem ? g.getItem(k, d) : d); };
    g.storage0.putMyVar = g.storage0.putMyVar || function(k, v) { if (typeof g.putMyVar === 'function') g.putMyVar(k, v); else if (g.setItem) g.setItem(k, v); };
  } else {
    g.storage0 = {
      getItem: function(k, d) { return typeof g.getMyVar === 'function' ? g.getMyVar(k, d) : d; },
      setItem: function(k, v) { if (typeof g.putMyVar === 'function') g.putMyVar(k, v); },
      getMyVar: function(k, d) { return typeof g.getMyVar === 'function' ? g.getMyVar(k, d) : d; },
      putMyVar: function(k, v) { if (typeof g.putMyVar === 'function') g.putMyVar(k, v); }
    };
  }

  g.jkdata = g.jkdata || {
    name: (typeof g.MY_RULE !== 'undefined' && g.MY_RULE.title) ? g.MY_RULE.title.replace(/^聚阅\s*·\s*/, '') : '',
    title: (typeof g.MY_RULE !== 'undefined' && g.MY_RULE.title) ? g.MY_RULE.title : ''
  };

  if (typeof g.$ === 'function') {
    var _orig$ = g.$;
    g.$ = function() {
      var res = (typeof _orig$ === 'function') ? _orig$.apply(null, arguments) : null;
      if (res && typeof res === 'object') {
        if (typeof res.rule !== 'function') {
          res.rule = function(r) { return String(this.url || this) + '@rule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); };
        }
        if (typeof res.lazyRule !== 'function') {
          res.lazyRule = function(r) { return String(this.url || this) + '@lazyRule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); };
        }
        return res;
      }
      var urlStr = (arguments[0] !== undefined && arguments[0] !== null) ? String(arguments[0]) : '';
      return {
        url: urlStr,
        rule: function(r) { return urlStr + '@rule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); },
        lazyRule: function(r) { return urlStr + '@lazyRule=' + (typeof r === 'function' ? '.js:(' + r.toString() + ')()' : String(r || '')); },
        toString: function() { return urlStr; }
      };
    };
    for (var k in _orig$) {
      if (k !== 'toString' && k !== 'rule' && k !== 'lazyRule') {
        g.$[k] = _orig$[k];
      }
    }
    g.$.toString = function(fn) {
      if (arguments.length === 0) return 'function $() { [native code] }';
      if (!fn) return '';
      if (typeof fn === 'function') {
        var args = Array.prototype.slice.call(arguments, 1);
        var passArgs = args.map(function(a) {
          try { return JSON.stringify(a); } catch(_) { return 'null'; }
        }).join(',');
        return '(' + fn.toString() + ')(' + passArgs + ')';
      }
      return String(fn);
    };
    g.$.require = g.$.require || function() { return {}; };
    g.$.fn = g.$.fn || {};
    g.$.fn.lazyRule = g.$.fn.lazyRule || function() { return ''; };
    g.$.fn.rule = g.$.fn.rule || function() { return ''; };
  }

  g.dynamicClass = g.dynamicClass || function() {
    var c = { 开启折叠: () => c, 源名称: () => c, 页码: () => c, 界面: () => c, 源码: () => c, 状态: () => c, 创建动态分类: () => c };
    return c;
  };

  function _resolveCurrentSource() {
    var currentRuleTitle = (typeof MY_RULE !== 'undefined') ? (MY_RULE.title || '') : '';
    if (globalThis._juCurrentSource && globalThis._juCurrentRuleTitle === currentRuleTitle) {
      return globalThis._juCurrentSource;
    }
    var raw = (typeof MY_RULE !== 'undefined' && MY_RULE._sourcePayload) ? MY_RULE._sourcePayload : {};
    if (!raw.extstr && typeof MY_RULE !== 'undefined') {
      var sj = MY_RULE.source_json || MY_RULE.sourceJson;
      if (sj) {
        try { raw = (typeof sj === 'object') ? sj : JSON.parse(sj); } catch(_) {}
      }
    }
    if (!raw.extstr && raw.url && typeof globalThis.readFile === 'function') {
      try { raw.extstr = globalThis.readFile(raw.url); } catch(_) {}
    }
    function _safeEval(c) {
      if (!c || typeof c !== 'string' || !c.trim()) return {};
      try { return eval('(' + c + ')'); } catch (e) { try { return eval(c); } catch (_) { return {}; } }
    }
    var p = typeof raw.parse === 'object' && raw.parse ? raw.parse : _safeEval(raw.parse);
    var ep = typeof raw.erparse === 'object' && raw.erparse ? raw.erparse : _safeEval(raw.erparse);
    if (raw.extstr) {
      var clean = String(raw.extstr).replace(/\blet\s+/g, 'var ').replace(/\bconst\s+/g, 'var ');
      try {
        var fn = new Function(clean + '\nreturn { parse: (typeof parse !== "undefined" ? parse : null), erparse: (typeof erparse !== "undefined" ? erparse : null) };');
        var res = fn();
        if (res && res.parse) p = Object.assign({}, res.parse, p);
        if (res && res.erparse) ep = Object.assign({}, res.erparse, ep);
      } catch (fnErr) {
        try {
          var parseTarget = null, erparseTarget = null;
          eval(clean.replace(/\bvar\s+parse\s*=/g, 'parseTarget =').replace(/\bvar\s+erparse\s*=/g, 'erparseTarget ='));
          if (parseTarget) p = Object.assign({}, parseTarget, p);
          if (erparseTarget) ep = Object.assign({}, erparseTarget, ep);
        } catch (evalErr) {
          if (typeof log === 'function') log('聚阅模板子源 extstr 解析提示: ' + (fnErr ? fnErr.message : '') + ' / ' + (evalErr ? evalErr.message : ''));
        }
      }
    }
    var pub = typeof raw.public === 'object' && raw.public ? raw.public : _safeEval(raw.public);
    globalThis.公共 = pub;
    globalThis._juCurrentRuleTitle = currentRuleTitle;
    globalThis._juCurrentSource = Object.assign({}, p, ep, { 公共: pub });
    return globalThis._juCurrentSource;
  }
  globalThis._resolveCurrentSource = _resolveCurrentSource;

  var engine = {
    home: function() {
      var s = _resolveCurrentSource();
      var d = [];
      try {
        if (typeof s['主页'] === 'function') d = s['主页']() || [];
        else if (typeof s.home === 'function') d = s.home() || [];
        else if (s['静态分类'] && typeof s['分类'] === 'function') {
          var first = typeof s['静态分类'] === 'string' ? (s['静态分类'].split('#')[0] || '') : '';
          d = s['分类'](first, 1) || [];
        } else if (typeof s['频道'] === 'object' && s['频道']) {
          d = [{ title: (s['作者'] || '聚阅') + ' · 频道首页', url: 'hiker://empty', col_type: 'text_center_1' }];
        } else {
          var ruleName = (typeof MY_RULE !== 'undefined' && MY_RULE.title) ? MY_RULE.title : '当前小程序';
          d = [{
            title: '““””<b><font color="#13B66A">' + ruleName + '</font></b>',
            desc: '该源未提供独立首页，请使用顶部搜索框检索内容',
            col_type: 'text_center_1',
            url: 'hiker://empty'
          }];
        }
      } catch (e) {
        d = [{ title: '主页加载异常: ' + e.message, desc: '请下拉刷新重试', url: 'hiker://empty', col_type: 'text_center_1' }];
      }
      setResult(d);
      return d;
    },
    search: function() {
      var s = _resolveCurrentSource();
      var kw = (typeof KEYWORD !== 'undefined') ? KEYWORD : ((typeof MY_KEYWORD !== 'undefined') ? MY_KEYWORD : '');
      var page = (typeof MY_PAGE !== 'undefined') ? MY_PAGE : 1;
      globalThis.name = kw; globalThis.page = page; globalThis.KEYWORD = kw; globalThis.MY_PAGE = page;
      var d = [];
      try {
        if (typeof s['搜索'] === 'function') d = s['搜索'](kw, page) || [];
        else if (typeof s.search === 'function') d = s.search(kw, page) || [];
      } catch (e) {
        d = [{ title: '搜索异常: ' + e.message, desc: '关键词: ' + kw, url: 'hiker://empty', col_type: 'text_center_1' }];
      }
      setResult(d);
      return d;
    },
    detail: function(subType) {
      var s = _resolveCurrentSource();
      var surl = (typeof MY_URL !== 'undefined') ? MY_URL : '';
      globalThis.surl = surl; globalThis.url = surl; globalThis.MY_URL = surl;
      try {
        var res = (typeof s['二级'] === 'function') ? s['二级'](surl) : (typeof s.detail === 'function' ? s.detail(surl) : null);
        if (!res) {
          setResult([]);
        } else if (Array.isArray(res)) {
          setResult(res);
        } else {
          var d = [];
          var title = res.detail1 || (typeof MY_PARAMS !== 'undefined' ? MY_PARAMS.title : '') || MY_RULE.title;
          var cover = res.img || (typeof MY_PARAMS !== 'undefined' ? MY_PARAMS.img : '') || '';
          var desc = res.detail2 || res.desc || '';
          d.push({ title: title, desc: desc, pic_url: cover, url: cover || 'hiker://empty', col_type: 'pic_1_card' });
          var isNovel = subType === '小说' || res.type === '小说';
          var lines = res.line || ['播放列表'];
          var rawLists = Array.isArray(res.list) ? (Array.isArray(res.list[0]) ? res.list : [res.list]) : [];
          rawLists.forEach(function(list, idx) {
            if (lines[idx]) d.push({ title: lines[idx], col_type: 'text_1' });
            (list || []).forEach(function(ep) {
              var itemUrl = ep.url;
              if (isNovel) {
                itemUrl = itemUrl + '#readTheme#';
              } else if (!itemUrl.includes('@lazyRule=')) {
                itemUrl = itemUrl + '@lazyRule=.js:$.require("hiker://page/template?rule=聚阅").lazy(input);';
              }
              d.push({ title: ep.title, url: itemUrl, col_type: isNovel ? 'text_2' : 'text_3' });
            });
          });
          setResult(d);
        }
      } catch (e) {
        setResult([{ title: '详情解析异常: ' + e.message, desc: surl, url: 'hiker://empty', col_type: 'text_center_1' }]);
      }
    },
    lazy: function(input) {
      var s = _resolveCurrentSource();
      var rawInput = (typeof input !== 'undefined' && input) ? input : ((typeof globalThis.input !== 'undefined') ? globalThis.input : '');
      try {
        if (typeof s['解析'] === 'function') return s['解析'](rawInput);
        if (typeof s.lazy === 'function') return s.lazy(rawInput);
        return rawInput;
      } catch (e) {
        return 'toast://解析失败: ' + (e.message || String(e));
      }
    }
  };

  $.exports = engine;
  return engine;
})();''';

  static HikerRule createTemplateHostRule() {
    return HikerRule(
      id: HikerRule.generateStableId('聚阅'),
      title: '聚阅',
      author: 'DeepCloud',
      version: '20261123',
      group: '聚阅',
      url: 'hiker://empty',
      colType: 'text_1',
      findRule: '''js:(function(){
        var d = [];
        d.push({
          title: '““””<b><font color="#13B66A">聚阅 · 规则模板中枢</font></b>',
          desc: '海阔视界聚阅子源解耦与模板运行容器',
          col_type: 'text_center_1',
          url: 'hiker://empty'
        });
        d.push({
          title: '💡 使用说明',
          desc: '复制任意聚阅口令，在主界面点击导入，系统将自动批量解耦为独立小程序并归入【聚阅】分组。',
          col_type: 'text_1',
          url: 'hiker://empty'
        });
        d.push({
          title: '✨ 原生分组',
          desc: '无需在此套娃看片，请返回主界面点击顶部【聚阅】分组，直接使用各个独立小程序！',
          col_type: 'text_1',
          url: 'hiker://empty'
        });
        setResult(d);
      })()''',
      searchUrl: 'hiker://empty?s=**',
      searchFind:
          '''js:setResult([{ title: '请在外部【聚阅】分组直接使用系统聚搜', col_type: 'text_1' }]);''',
      pages: jsonEncode([
        {
          'name': 'import',
          'path': 'import',
          'rule':
              "js:(function(){ return 'toast://请直接在软件主界面粘贴口令，系统将自动批量解耦！'; })();"
        },
        {
          'name': 'template',
          'path': 'template',
          'rule': templatePageScript,
        }
      ]),
    );
  }
}
