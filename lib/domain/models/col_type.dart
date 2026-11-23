/// 海阔视界 60 栅格排版系统枚举
/// 严格对齐移动端 Android ArticleColTypeEnum 规范 (V8.81)
enum ArticleColType {
  // --- 文字类 ---
  text1('text_1', 60),
  text2('text_2', 30),
  text3('text_3', 20),
  text4('text_4', 15),
  text5('text_5', 12),
  textCenter1('text_center_1', 60),

  // --- 电影卡片类 ---
  movie1('movie_1', 60),
  movie2('movie_2', 30),
  movie3('movie_3', 20),
  movie1LeftPic('movie_1_left_pic', 60),
  movie1VerticalPic('movie_1_vertical_pic', 60),
  movie1VerticalPicBlur('movie_1_vertical_pic_blur', 60),
  movie3Marquee('movie_3_marquee', 20),

  // --- 图片类 ---
  pic1('pic_1', 60),
  pic2('pic_2', 30),
  pic3('pic_3', 20),
  pic1Full('pic_1_full', 60),
  pic1Center('pic_1_center', 60),
  pic1Card('pic_1_card', 60),
  pic2Card('pic_2_card', 30),
  pic3Square('pic_3_square', 20),

  // --- 卡片图片类 (card_pic) ---
  cardPic1('card_pic_1', 60),
  cardPic2('card_pic_2', 30),
  cardPic3('card_pic_3', 20),
  cardPic3Center('card_pic_3_center', 20),
  cardPic22('card_pic_2_2', 30),
  cardPic22Left('card_pic_2_2_left', 30),

  // --- 图标类 ---
  icon1Search('icon_1_search', 60),
  icon1LeftPic('icon_1_left_pic', 60),
  icon2('icon_2', 30),
  icon2Round('icon_2_round', 30),
  icon3RoundFill('icon_3_round_fill', 20),
  icon3Fill('icon_3_fill', 20),
  icon3Small('icon_small_3', 20),
  icon4('icon_4', 15),
  icon4Card('icon_4_card', 15),
  icon4Small('icon_small_4', 15),
  icon4Round('icon_round_4', 15),
  icon4RoundSmall('icon_round_small_4', 15),
  icon5('icon_5', 12),
  icon5NoCrop('icon_5_no_crop', 12),

  // --- 特殊类 ---
  bannerCarousel('banner_carousel', 60),
  avatar('avatar', 60),
  textIcon('text_icon', 60),
  scrollButton('scroll_button', 60),
  flexButton('flex_button', 60),
  input('input', 60),
  video('video', 60),
  x5WebviewSingle('x5_webview_single', 60),
  richText('rich_text', 60),
  longText('long_text', 60),
  line('line', 60),
  lineBlank('line_blank', 60),
  blankBlock('blank_block', 60),
  bigBlankBlock('big_blank_block', 60),
  bigBigBlankBlock('big_big_blank_block', 60),
  header('header', 60),
  footer('footer', 60);

  final String code;
  final int spanCount; // 基于 60 栅格体系的占跨列数

  const ArticleColType(this.code, this.spanCount);

  static ArticleColType fromString(String? typeStr, {bool hasImage = false}) {
    if (typeStr == null || typeStr.isEmpty) {
      return hasImage ? ArticleColType.movie3 : ArticleColType.text1;
    }
    var normalized = typeStr.trim().toLowerCase().replaceAll('-', '_');

    // 剥离海阔复合尺寸与行内样式语法参数，例如 movie_3{height: 120}、pic_1{16:9}、movie_3{0.5}
    if (normalized.contains('{')) {
      normalized = normalized.split('{').first.trim();
    }

    // 1. 精确匹配标准枚举编码
    for (final type in ArticleColType.values) {
      if (type.code == normalized) {
        return type;
      }
    }

    // 2. 常见海阔视界别名与历史变体归一化
    switch (normalized) {
      // 轮播组件
      case 'banner':
      case 'banner_carousel':
        return ArticleColType.bannerCarousel;

      // card_pic 系列别名
      case 'card_pic_1':
      case 'pic_1_card':
        return ArticleColType.cardPic1;
      case 'card_pic_2':
        return ArticleColType.cardPic2;
      case 'card_pic_3':
        return ArticleColType.cardPic3;
      case 'card_pic_2_2':
        return ArticleColType.cardPic22;
      case 'card_pic_2_2_left':
        return ArticleColType.cardPic22Left;

      // header/footer 别名
      case 'header':
        return ArticleColType.header;
      case 'footer':
        return ArticleColType.footer;

      // 文字别名
      case 'title':
      case 'title_1':
      case 'head':
        return ArticleColType.text1;
      case 'text_center':
      case 'center_text':
        return ArticleColType.textCenter1;

      // 图标别名
      case 'icon_3':
      case 'icon_round_3':
      case 'avatar_round':
        return ArticleColType.icon3RoundFill;
      case 'icon_3_fill':
        return ArticleColType.icon3Fill;
      case 'icon_3_small':
      case 'icon_small_3':
        return ArticleColType.icon3Small;
      case 'icon_small_4':
        return ArticleColType.icon4Small;
      case 'icon_round_4':
        return ArticleColType.icon4Round;
      case 'icon_round_small_4':
        return ArticleColType.icon4RoundSmall;
      case 'icon_1_search':
        return ArticleColType.icon1Search;
      case 'icon_1_left_pic':
        return ArticleColType.icon1LeftPic;
      case 'icon_2_round':
        return ArticleColType.icon2Round;
      case 'icon_4_card':
        return ArticleColType.icon4Card;
      case 'icon_5_no_crop':
        return ArticleColType.icon5NoCrop;

      // pic 系列别名
      case 'pic_1_full':
        return ArticleColType.pic1Full;
      case 'pic_1_center':
        return ArticleColType.pic1Center;
      case 'pic_2_card':
        return ArticleColType.pic2Card;
      case 'pic_3_square':
        return ArticleColType.pic3Square;
      case 'movie_3_marquee':
        return ArticleColType.movie3Marquee;

      // 搜索与输入框别名
      case 'search':
      case 'search_box':
      case 'search_bar':
      case 'input_search':
      case 'edit':
        return ArticleColType.input;

      // 其它别名
      case 'x5':
      case 'x5_webview':
      case 'x5_webview_single':
      case 'x5_webview_single_no_js':
      case 'webview':
      case 'web_view':
        return ArticleColType.x5WebviewSingle;
      case 'button':
      case 'buttons':
      case 'tag':
      case 'tags':
        return ArticleColType.flexButton;
      case 'hr':
      case 'divider':
        return ArticleColType.line;
      case 'space':
      case 'blank':
        return ArticleColType.lineBlank;
      case 'big_blank_block':
        return ArticleColType.bigBlankBlock;
      case 'big_big_blank_block':
        return ArticleColType.bigBigBlankBlock;
      case 'avatar':
        return ArticleColType.avatar;
      case 'text_icon':
        return ArticleColType.textIcon;
    }

    return ArticleColType.movie3;
  }
}
