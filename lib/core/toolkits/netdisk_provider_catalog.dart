/// 网盘账号提供方元信息（仅含官方登录页与域名映射，零预置凭据）
class NetdiskProviderMeta {
  final String provider;
  final String title;
  final String loginUrl;
  final String referer;
  final String iconColor;
  final bool supportsQrLogin;
  final bool allowRawToken;
  final bool tokenOnly;
  final bool bearerTokenHeader;
  final String credentialLabel;
  final List<String> aliases;
  final List<String> cookieDomains;
  final List<String> streamDomains;
  final List<String> shareDomains;
  final List<String> authCookieKeys;
  final List<String> hikerVarKeys;
  final List<String> tvboxExtendKeys;

  const NetdiskProviderMeta({
    required this.provider,
    required this.title,
    required this.loginUrl,
    required this.referer,
    required this.iconColor,
    required this.cookieDomains,
    required this.authCookieKeys,
    this.supportsQrLogin = false,
    this.allowRawToken = false,
    this.tokenOnly = false,
    this.bearerTokenHeader = false,
    this.credentialLabel = 'Cookie',
    this.aliases = const [],
    this.streamDomains = const [],
    this.shareDomains = const [],
    this.hikerVarKeys = const [],
    this.tvboxExtendKeys = const [],
  });

  bool matchesHost(String host, {bool includeStreamDomains = false}) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty) return false;
    bool hit(String domain) => h == domain || h.endsWith('.$domain');
    if (cookieDomains.any(hit)) return true;
    return includeStreamDomains && streamDomains.any(hit);
  }

  bool matchesShareUrl(String lowerUrl) {
    for (final domain in shareDomains) {
      if (lowerUrl.contains('$domain/s/') ||
          lowerUrl.contains('$domain/t/') ||
          lowerUrl.contains('$domain/web/share')) {
        return true;
      }
    }
    return false;
  }
}

/// 纯白盒八大主流网盘元信息目录（夸克 / UC / 百度 / 阿里 / 迅雷 / 115 / 天翼 / 123）
const Map<String, NetdiskProviderMeta> kNetdiskProviderCatalog = {
  'quark': NetdiskProviderMeta(
    provider: 'quark',
    title: '夸克网盘',
    loginUrl: 'https://pan.quark.cn/',
    referer: 'https://pan.quark.cn/',
    iconColor: 'blue',
    supportsQrLogin: true,
    aliases: ['quark', '夸克', '夸克网盘'],
    cookieDomains: ['pan.quark.cn', 'drive.quark.cn', 'drive-pc.quark.cn', 'quark.cn'],
    streamDomains: ['quark.cn'],
    shareDomains: ['pan.quark.cn'],
    authCookieKeys: ['__puus', 'Video-Auth'],
    hikerVarKeys: ['quark_cookie', 'quarkCookie'],
    tvboxExtendKeys: ['quark_cookie', 'quarkCookie'],
  ),
  'uc': NetdiskProviderMeta(
    provider: 'uc',
    title: 'UC 网盘',
    loginUrl: 'https://drive.uc.cn/',
    referer: 'https://drive.uc.cn/',
    iconColor: 'amber',
    supportsQrLogin: true,
    aliases: ['uc', 'uc网盘', 'uc 云盘'],
    cookieDomains: ['drive.uc.cn', 'uc.cn', 'www.uc.cn'],
    streamDomains: ['uc.cn'],
    shareDomains: ['drive.uc.cn'],
    authCookieKeys: ['__puus', 'Video-Auth'],
    hikerVarKeys: ['uc_cookie', 'ucCookie'],
    tvboxExtendKeys: ['uc_cookie', 'ucCookie'],
  ),
  'baidu': NetdiskProviderMeta(
    provider: 'baidu',
    title: '百度网盘',
    loginUrl: 'https://pan.baidu.com/',
    referer: 'https://pan.baidu.com/',
    iconColor: 'purple',
    supportsQrLogin: true,
    aliases: ['baidu', 'bd', '百度', '百度网盘'],
    cookieDomains: ['pan.baidu.com', 'yun.baidu.com', 'baidu.com'],
    streamDomains: ['baidu.com', 'baidupcs.com'],
    shareDomains: ['pan.baidu.com', 'yun.baidu.com'],
    authCookieKeys: ['BDUSS', 'STOKEN'],
    hikerVarKeys: ['baidu_cookie', 'baiduCookie'],
    tvboxExtendKeys: ['baidu_cookie', 'baiduCookie'],
  ),
  'alipan': NetdiskProviderMeta(
    provider: 'alipan',
    title: '阿里云盘',
    loginUrl: 'https://www.aliyundrive.com/',
    referer: 'https://www.aliyundrive.com/',
    iconColor: 'indigo',
    supportsQrLogin: true,
    allowRawToken: true,
    tokenOnly: true,
    credentialLabel: 'Token',
    aliases: ['alipan', 'aliyun', 'aliyundrive', 'ali', '阿里', '阿里云盘'],
    cookieDomains: ['aliyundrive.com', 'alipan.com'],
    streamDomains: ['aliyundrive.com', 'alipan.com', 'alicloudccp.com'],
    shareDomains: ['aliyundrive.com', 'alipan.com'],
    authCookieKeys: ['refresh_token', 'token'],
    hikerVarKeys: ['ali_token', 'alipan_token'],
    tvboxExtendKeys: ['ali_token', 'alipan_token', 'token'],
  ),
  'thunder': NetdiskProviderMeta(
    provider: 'thunder',
    title: '迅雷云盘',
    loginUrl: 'https://pan.xunlei.com/',
    referer: 'https://pan.xunlei.com/',
    iconColor: 'cyan',
    supportsQrLogin: false,
    allowRawToken: true,
    credentialLabel: 'Cookie / Token',
    aliases: ['thunder', 'xunlei', 'xunleipan', '迅雷', '迅雷云盘'],
    cookieDomains: ['pan.xunlei.com', 'xunlei.com', 'api-pan.xunlei.com', 'xluser-ssl.xunlei.com'],
    streamDomains: ['xunlei.com', 'sandai.net', 'xlcdn.com'],
    shareDomains: ['pan.xunlei.com'],
    authCookieKeys: ['sessionid', 'userid', 'xpan_token', 'refresh_token', 'token'],
    hikerVarKeys: ['thunder_cookie', 'xunlei_cookie', 'pan_thunder_cookie'],
    tvboxExtendKeys: ['pan_thunder_cookie', 'thunder_cookie', 'xunlei_cookie'],
  ),
  'pan115': NetdiskProviderMeta(
    provider: 'pan115',
    title: '115 网盘',
    loginUrl: 'https://115.com/',
    referer: 'https://115.com/',
    iconColor: 'rose',
    supportsQrLogin: false,
    aliases: ['pan115', '115', '115pan', '115网盘', '115 网盘'],
    cookieDomains: ['115.com', 'webapi.115.com', 'proapi.115.com', 'anxia.com'],
    streamDomains: ['115.com', '115cdn.com', 'anxia.com'],
    shareDomains: ['115.com', 'anxia.com', '115cdn.com'],
    authCookieKeys: ['UID', 'CID', 'SEID', 'KID'],
    hikerVarKeys: ['pan_115_cookie', 'cookie_115', '115_cookie'],
    tvboxExtendKeys: ['pan_115_cookie', 'cookie_115', '115_cookie'],
  ),
  'tianyi': NetdiskProviderMeta(
    provider: 'tianyi',
    title: '天翼云盘',
    loginUrl: 'https://cloud.189.cn/',
    referer: 'https://cloud.189.cn/',
    iconColor: 'emerald',
    supportsQrLogin: false,
    aliases: ['tianyi', '189', 'cloud189', '天翼', '天翼云盘'],
    cookieDomains: ['cloud.189.cn', 'e.189.cn', 'api.cloud.189.cn', '189.cn'],
    streamDomains: ['189.cn', 'ctyunxs.cn'],
    shareDomains: ['cloud.189.cn'],
    authCookieKeys: ['COOKIE_LOGIN_USER', 'SESSIONKEY', 'SSOLoginState'],
    hikerVarKeys: ['tianyi_cookie', 'cloud189_cookie'],
    tvboxExtendKeys: ['tianyi_cookie', 'cloud189_cookie'],
  ),
  'pan123': NetdiskProviderMeta(
    provider: 'pan123',
    title: '123 云盘',
    loginUrl: 'https://www.123pan.com/',
    referer: 'https://www.123pan.com/',
    iconColor: 'teal',
    supportsQrLogin: false,
    allowRawToken: true,
    bearerTokenHeader: true,
    credentialLabel: 'Token / Cookie',
    aliases: ['pan123', '123', '123pan', '123云盘', '123 云盘'],
    cookieDomains: ['www.123pan.com', '123pan.com', 'www.123684.com', '123684.com', 'www.123865.com', '123865.com'],
    streamDomains: ['123pan.com', '123pan.cn', '123684.com', '123865.com', '123912.com'],
    shareDomains: ['123pan.com', '123684.com', '123865.com', '123912.com'],
    authCookieKeys: ['authorToken', 'authorization', 'token', 'refresh_token'],
    hikerVarKeys: ['pan123_token', '123pan_token', '123_token', 'pan123_cookie'],
    tvboxExtendKeys: ['pan123_token', '123pan_token', '123_token'],
  ),
};
