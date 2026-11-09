/// 海阔视界 60 栅格排版系统枚举
/// 严格对齐移动端 Android ArticleColTypeEnum 规范
enum ArticleColType {
  text1('text_1', 60),
  text2('text_2', 30),
  text3('text_3', 20),
  text4('text_4', 15),
  text5('text_5', 12),
  textCenter1('text_center_1', 60),
  
  movie1('movie_1', 60),
  movie2('movie_2', 30),
  movie3('movie_3', 20),
  movie1LeftPic('movie_1_left_pic', 60),
  movie1VerticalPic('movie_1_vertical_pic', 60),
  movie1VerticalPicBlur('movie_1_vertical_pic_blur', 60),
  
  pic1('pic_1', 60),
  pic2('pic_2', 30),
  pic3('pic_3', 20),
  pic1Center('pic_1_center', 60),
  pic1Card('pic_1_card', 60),
  
  icon2('icon_2', 30),
  icon3RoundFill('icon_3_round_fill', 20),
  icon4('icon_4', 15),
  icon5('icon_5', 12),
  
  scrollButton('scroll_button', 60),
  flexButton('flex_button', 15),
  input('input', 60),
  video('video', 60),
  x5WebviewSingle('x5_webview_single', 60),
  line('line', 60),
  lineBlank('line_blank', 60),
  blankBlock('blank_block', 60);

  final String code;
  final int spanCount; // 基于 60 栅格体系的占跨列数

  const ArticleColType(this.code, this.spanCount);

  static ArticleColType fromString(String? typeStr) {
    if (typeStr == null || typeStr.isEmpty) return ArticleColType.movie3;
    for (final type in ArticleColType.values) {
      if (type.code.toLowerCase() == typeStr.toLowerCase()) {
        return type;
      }
    }
    return ArticleColType.movie3;
  }
}
