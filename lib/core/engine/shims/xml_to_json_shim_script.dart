/// 海阔视界 JS 垫片：中立标准 XML 转 JSON 构建器（已收敛至 packages/hiker-shims/src/xml-to-json-shim.js）
class HikerXmlToJsonShimScript {
  HikerXmlToJsonShimScript._();

  static String build() {
    return r'''
      if (typeof HikerCoreShim !== 'undefined' && typeof HikerCoreShim.createXmlToJsonClass === 'function') {
        global.__createXmlToJsonClass = HikerCoreShim.createXmlToJsonClass;
      }
    ''';
  }
}
