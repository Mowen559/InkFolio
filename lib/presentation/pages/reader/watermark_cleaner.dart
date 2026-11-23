/// 小说防盗水印与干扰文本清洗器 (WatermarkCleaner)
///
/// 解决海阔视界与小说规则生态中的牛皮癣防盗水印难题：
/// 1. 过滤零宽字符与隐形混淆字符（\u200B-\u200D, \uFEFF 等）；
/// 2. 剥离残留的 HTML 隐形标签（<style>, <script>, display:none 等）；
/// 3. 清洗常见防盗域名、牛皮癣广告单行特征。
class WatermarkCleaner {
  WatermarkCleaner._();

  // 1. 零宽与特殊隐形控制字符
  static final RegExp _zeroWidthRegex = RegExp(
    r'[\u200B-\u200D\uFEFF\u200E\u200F\u202A-\u202E]',
  );

  // 2. 残留 HTML 标签与伪装元素 (例如 display:none, <style> 等)
  static final RegExp _htmlHiddenTagsRegex = RegExp(
    r'<(?:style|script|svg|noscript)[^>]*>[\s\S]*?<\/(?:style|script|svg|noscript)>|<[^>]*style=["\x27][^"\x27]*(?:display:\s*none|font-size:\s*0)[^"\x27]*["\x27][^>]*>[\s\S]*?<\/[^>]+>|<[^>]+>',
    caseSensitive: false,
  );

  // 3. 常见防盗与域名牛皮癣单行特征
  static final RegExp _adWatermarkLineRegex = RegExp(
    r'^\s*(?:'
    r'(?:最新网址|本站域名|记住本站|永久网址|官网地址|首发网址|请访问|无广告阅读|天才一秒记住|笔趣阁)[^\r\n]{0,60}'
    r'|'
    r'(?:防盗章节|防盗提示|请到正版网站|本章内容防盗|防盗防盗|本章未完，请点击下一页)[^\r\n]{0,40}'
    r')\s*$',
    multiLine: true,
    caseSensitive: false,
  );

  // 4. 多余换行压缩
  static final RegExp _excessiveNewlinesRegex = RegExp(r'\n{3,}');

  /// 清洗正文文本中的水印与干扰噪声
  static String clean(String text) {
    if (text.isEmpty) return text;

    // 1. 清理零宽隐形字符
    var cleaned = text.replaceAll(_zeroWidthRegex, '');

    // 2. 清洗隐藏 HTML 标签与残余标签
    if (cleaned.contains('<') && cleaned.contains('>')) {
      cleaned = cleaned.replaceAll(_htmlHiddenTagsRegex, '');
    }

    // 3. 过滤典型防盗牛皮癣行
    cleaned = cleaned.replaceAll(_adWatermarkLineRegex, '');

    // 4. 压缩连续空行
    cleaned = cleaned.replaceAll(_excessiveNewlinesRegex, '\n\n');

    return cleaned.trim();
  }
}
