/// 海阔视界 JS 垫片：中立标准 XML 转 JSON 构建器（兼容 XmlToJson$Builder）
class HikerXmlToJsonShimScript {
  HikerXmlToJsonShimScript._();

  static String build() {
    return r'''
      var _decodeXmlEntities = function(str) {
        if (!str) return '';
        return String(str)
          .replace(/&lt;/g, '<')
          .replace(/&gt;/g, '>')
          .replace(/&quot;/g, '"')
          .replace(/&apos;/g, "'")
          .replace(/&#x([0-9a-fA-F]+);/g, function(_, h) { return String.fromCharCode(parseInt(h, 16)); })
          .replace(/&#([0-9]+);/g, function(_, d) { return String.fromCharCode(parseInt(d, 10)); })
          .replace(/&amp;/g, '&');
      };

      var _parseXmlAttrs = function(attrStr, target) {
        if (!attrStr) return false;
        var hasAttr = false;
        var re = /([A-Za-z_][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/g;
        var m;
        while ((m = re.exec(attrStr)) !== null) {
          target[m[1]] = _decodeXmlEntities(m[2] !== undefined ? m[2] : m[3]);
          hasAttr = true;
        }
        return hasAttr;
      };

      var _finalizeXmlNode = function(node) {
        var keys = Object.keys(node.attrs);
        var childKeys = Object.keys(node.children);
        var txt = node.text.trim();
        if (keys.length === 0 && childKeys.length === 0) return txt;
        var out = {};
        for (var i = 0; i < keys.length; i++) out[keys[i]] = node.attrs[keys[i]];
        for (var j = 0; j < childKeys.length; j++) out[childKeys[j]] = node.children[childKeys[j]];
        if (txt.length > 0 || (keys.length > 0 && childKeys.length === 0)) {
          if (txt.length > 0) out.content = txt;
          else if (out.content === undefined) out.content = '';
        }
        return out;
      };

      var _appendXmlChild = function(parent, tagName, val) {
        if (Object.prototype.hasOwnProperty.call(parent.children, tagName)) {
          if (!Array.isArray(parent.children[tagName])) {
            parent.children[tagName] = [parent.children[tagName]];
          }
          parent.children[tagName].push(val);
        } else {
          parent.children[tagName] = val;
        }
      };

      var _parseXmlToJsonObj = function(xmlRaw) {
        var xml = String(xmlRaw || '').replace(/^\uFEFF/, '');
        xml = xml.replace(/<\?[\s\S]*?\?>/g, '').replace(/<!--[\s\S]*?-->/g, '').replace(/<!DOCTYPE[^>]*>/gi, '');
        var root = { attrs: {}, children: {}, text: '' };
        var stack = [root];
        var tokenRe = /<!\[CDATA\[([\s\S]*?)\]\]>|<\/([A-Za-z_][\w:.-]*)\s*>|<([A-Za-z_][\w:.-]*)([^>]*?)(\/?)>/g;
        var lastIdx = 0;
        var m;
        while ((m = tokenRe.exec(xml)) !== null) {
          if (m.index > lastIdx) {
            stack[stack.length - 1].text += _decodeXmlEntities(xml.slice(lastIdx, m.index));
          }
          lastIdx = tokenRe.lastIndex;
          if (m[1] !== undefined) {
            stack[stack.length - 1].text += m[1];
          } else if (m[2] !== undefined) {
            if (stack.length > 1) {
              var finished = stack.pop();
              _appendXmlChild(stack[stack.length - 1], finished.tag, _finalizeXmlNode(finished));
            }
          } else if (m[3] !== undefined) {
            var elem = { tag: m[3], attrs: {}, children: {}, text: '' };
            _parseXmlAttrs(m[4], elem.attrs);
            if (m[5] === '/') {
              _appendXmlChild(stack[stack.length - 1], elem.tag, _finalizeXmlNode(elem));
            } else {
              stack.push(elem);
            }
          }
        }
        while (stack.length > 1) {
          var rest = stack.pop();
          _appendXmlChild(stack[stack.length - 1], rest.tag, _finalizeXmlNode(rest));
        }
        return root.children;
      };

      var _createXmlToJsonBuilder = function(initXml) {
        var _src = initXml !== undefined ? String(initXml || '') : '';
        var instance = {
          source: function(xmlStr) { _src = String(xmlStr || ''); return instance; },
          build: function() {
            var parsed = _parseXmlToJsonObj(_src);
            var jsonStr = JSON.stringify(parsed);
            return {
              toString: function() { return jsonStr; },
              toJson: function() { return parsed; }
            };
          }
        };
        return instance;
      };

      global.__createXmlToJsonClass = function() {
        var _clsSrc = '';
        var _Cls = function(initXml) {
          return _createXmlToJsonBuilder(initXml);
        };
        _Cls.source = function(xmlStr) {
          _clsSrc = String(xmlStr || '');
          return _createXmlToJsonBuilder(_clsSrc);
        };
        _Cls.build = function() {
          return _createXmlToJsonBuilder(_clsSrc).build();
        };
        return _Cls;
      };
    ''';
  }
}
