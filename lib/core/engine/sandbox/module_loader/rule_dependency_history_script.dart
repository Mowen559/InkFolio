/// 规则级已加载顶层依赖历史记录与按需恢复辅助脚本（纯中立元数据，零第三方硬编码）
class RuleDependencyHistoryScript {
  RuleDependencyHistoryScript._();

  static String build() {
    return '''
      global.__ruleTopDepsCache = global.__ruleTopDepsCache || {};
      global.__recordRuleTopRequire = function(depPath) {
        try {
          var p = String(depPath || '').trim();
          if (!p || p.indexOf('subPage') === 0) return;
          if (p.indexOf('http://') !== 0 && p.indexOf('https://') !== 0 && p.indexOf('hiker://files/') !== 0 && p.indexOf('file://') !== 0) return;
          var title = (global.MY_RULE && global.MY_RULE.title) ? String(global.MY_RULE.title).trim() : '';
          if (!title) return;
          var mem = global.__ruleTopDepsCache[title] || [];
          if (mem.indexOf(p) === -1) {
            mem.push(p);
            if (mem.length > 8) mem = mem.slice(mem.length - 8);
            global.__ruleTopDepsCache[title] = mem;
          }
          if (typeof global.readFile === 'function' && typeof global.writeFile === 'function' && typeof global.md5 === 'function') {
            var h = global.md5(title);
            if (h) {
              var idxPath = 'hiker://files/libs_lkg/__rule_top_deps_' + h + '.json';
              var cur = [];
              try {
                if (typeof global.fileExist === 'function' && global.fileExist(idxPath)) {
                  var parsed = JSON.parse(String(global.readFile(idxPath) || '[]'));
                  if (Array.isArray(parsed)) cur = parsed;
                }
              } catch (_) {}
              if (cur.indexOf(p) === -1) {
                cur.push(p);
                if (cur.length > 8) cur = cur.slice(cur.length - 8);
                global.writeFile(idxPath, JSON.stringify(cur));
              }
            }
          }
        } catch (_) {}
      };
      global.__getRuleTopRequires = function() {
        try {
          var title = (global.MY_RULE && global.MY_RULE.title) ? String(global.MY_RULE.title).trim() : '';
          if (!title) return [];
          var out = [];
          var mem = global.__ruleTopDepsCache && global.__ruleTopDepsCache[title];
          if (Array.isArray(mem)) {
            for (var i = 0; i < mem.length; i++) {
              if (out.indexOf(mem[i]) === -1) out.push(mem[i]);
            }
          }
          if (typeof global.readFile === 'function' && typeof global.fileExist === 'function' && typeof global.md5 === 'function') {
            var h = global.md5(title);
            if (h) {
              var idxPath = 'hiker://files/libs_lkg/__rule_top_deps_' + h + '.json';
              if (global.fileExist(idxPath)) {
                var disk = JSON.parse(String(global.readFile(idxPath) || '[]'));
                if (Array.isArray(disk)) {
                  for (var j = 0; j < disk.length; j++) {
                    if (out.indexOf(disk[j]) === -1) out.push(disk[j]);
                  }
                }
              }
            }
          }
          return out;
        } catch (_) {
          return [];
        }
      };
      global.__reattachCachedExports = function(cached, isInlineRequire) {
        if (!isInlineRequire || !cached || typeof cached !== 'object') return;
        for (var k in cached) {
          if (Object.prototype.hasOwnProperty.call(cached, k) &&
              typeof global[k] === 'undefined' &&
              k !== 'home' && k !== 'search' && k !== 'detail' && k !== 'er' && k !== 'sdetail' && k !== 'searchFind') {
            global[k] = cached[k];
          }
        }
      };
    ''';
  }
}
