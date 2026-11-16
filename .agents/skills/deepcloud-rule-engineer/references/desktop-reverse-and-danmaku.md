# 桌面客户端深度逆向、全网弹幕网关与码率置顶工程手册 (Desktop Reverse & Danmaku Architecture)

> **核心宗旨**：当目标站点拥有专属客户端（Electron / Flutter / 原生 App）时，优先逆向其私有协议与本地网关；在规则合成时，必须做到 **大屏轮播 21:9 沉浸**、**官方细分频道 100% 对齐**、**最高码率原画置顶** 与 **DDP 全网弹幕免签装填**。

---

## 一、桌面客户端 (Flutter / Electron / Rust) 逆向探测拓扑

现代桌面影音客户端（如《动漫共和国概念版》等）通常采用「原生前端 UI + 本地微内核网关 + 远程私有业务中枢」的分层架构：

### 1. 资产与日志定位路径
- **应用安装目录**（如 `D:\太极\动漫共和国概念版\`）：
  - `data/app.so`：Flutter 编译后的 AOT 机器码与硬编码 API 字符串。
  - `electron_bridge.dll`：Rust 编写的本地网关动态库，负责协议加解密、请求签名、视频直链探测与 LUA 脚本执行。
- **本地运行时缓存与日志目录**（位于 `%LOCALAPPDATA%`）：
  - `%LOCALAPPDATA%/dmghg-electron/app.sqlite`：存储 `storage_state`、`host_config` 与用户未登录状态下的本地凭据。
  - `%LOCALAPPDATA%/dmghg-rust/bridge.log`：记录客户端向私有网关发起的所有原始 HTTP 请求路由与状态。
  - `%LOCALAPPDATA%/dmghg-rust/app.log`：记录前端渲染层的启动与各模块装载状态。

### 2. 私有协议特征提取 (Reverse Signatures)
在逆向中提取的关键标头协议：
```http
APPID: 4150439554430627
X-VERSION: 1.0.0
ts: 1793258835218
requrl: /pc/video/detail
X-Token: <token>
Authentication: <auth_token>
```
常用业务核心路由：
- 轮播图：`GET /pc/banners`
- 频道分类：`GET /pc/channel` 与 `GET /pc/channel/{id}`
- 视频列表：`GET /pc/video/list`
- 视频详情：`GET /pc/video/detail`
- 播放直链解析：`GET /pc/video/play` (结合 LUA / Python 脚本解密)
- 弹幕数据：`GET /pc/danmu`

---

## 二、大屏轮播沉浸式规范 (Banner Carousel 21:9)

### 1. 规避反例
在 PC 桌面宽屏上，**严禁将今日焦点大作使用多个小海报（`card_pic_2`）粗暴并排拼接**！这种做法在移动端尚可，但在桌面宽屏上会导致图片严重挤压变形，违背现代桌面客户端的设计质感。

### 2. 标准实现契约
必须使用 DeepCloud 视界引擎原生支持的 `col_type: "banner_carousel"`，并注入 `extra.slides`：

```javascript
// 提取网页/API 轮播大图数据
var slides = [];
var swiperSlides = pdfa(homeHtml, '.swiper-slide');
for (var s = 0; s < swiperSlides.length; s++) {
  var sSlide = swiperSlides[s];
  var bStyle = pdfh(sSlide, 'a.banner&&style') || '';
  if (bStyle) {
    var mBg = bStyle.match(/url\(([^)]+)\)/);
    var bHref = pd(sSlide, 'a.banner&&href', 'https://www.target.com');
    var sTitle = pdfh(sSlide, '.v-title span&&Text') || '精彩热播';
    var sDesc = pdfh(sSlide, '.v-ins p&&Text') || '沉浸画质 · 点击直达';
    if (mBg && bHref) {
      slides.push({
        title: sTitle,
        desc: sDesc,
        img: cleanPic(mBg[1].replace(/['"]/g, '')),
        url: bHref
      });
    }
  }
}

if (slides.length > 0) {
  d.push({
    title: slides[0].title,
    desc: slides[0].desc,
    pic_url: slides[0].img,
    url: slides[0].url,
    col_type: 'banner_carousel',
    extra: {
      autoplay: true,
      interval: 4500,
      aspectRatio: '21/9',
      slides: slides
    }
  });
}
```

---

## 三、官方细分导航分类多源映射法 (Multi-Dimension Category Mapping)

### 1. 现实痛点
大多数 CMS 源站（如 MacCMS）其顶级 `vod/type` 往往只有少数粗分类（例如只有：TV动画、剧场版、电影、短剧），而原版客户端或用户往往明确要求对齐 9 大官方分类（例如：**首页、日漫、国漫、剧场、美漫、特摄、少儿、动态漫、猜你想看**）。

### 2. 四维复合映射矩阵

```mermaid
flowchart TD
    Req["分类请求: fyclass"] --> Match{"判断分类标识"}
    Match -->|home| C1["首页模式: banner_carousel + 热门精选模块"]
    Match -->|riman / guoman / meiman| C2["地区维度: vod/show/area/{日本|大陆|美国}/id/1"]
    Match -->|juchang| C3["类别维度: vod/show/id/2 (剧场版)"]
    Match -->|teshe / shaoer / dongtaiman| C4["长尾搜索聚合: vod/search/page/{page}/wd/{特摄|少儿|动态漫画}"]
    Match -->|guess| C5["口碑排行: vod/show/by/score/id/1 (高分精选)"]
```

### 3. 卡片选择器自适应
分类列表页与搜索结果页的 DOM 结构往往存在差异（例如分类页是 `.module-poster-item`，搜索页是 `.module-card-item`）。在提取卡片时必须做好双重自适应：
```javascript
var items = isSearchType 
  ? (pdfa(catHtml, '.module-card-item') || pdfa(catHtml, '.module-item'))
  : (pdfa(catHtml, '.module-poster-item') || pdfa(catHtml, '.module-item'));
```

---

## 四、最高码率原画置顶与线路防误杀铁律 (Bitrate-First & Line Guard)

### 1. 致命踩坑教训
1. **线路过度精简导致“仅剩一种”**：严禁以“集数不同”或简单排序为由，将备选线路直接全部切除并固定死写一个假名称，导致用户丢失线路切换自由；
2. **低码率切片被误当第一名**：部分源站的备用切片虽然集数全，但码率仅 800kbps（假1080P），而真正的超高清原画专线（4042kbps）往往在 `稳定线` 中。若单凭集数打分，会导致低画质上位，画面严重发糊！

### 2. 标准线路处理流水线
```javascript
var blocked = ['TX', 'YK', 'BL', '优酷', '腾讯', '爱奇艺', 'B站']; // 仅过滤外部跳链广告
var validLines = [];

for (var t = 0; t < playLists.length; t++) {
  var rawName = tabs[t] ? pdfh(tabs[t], '&&Text') : ('线路' + (t + 1));
  var epLinks = pdfa(playLists[t], '.module-play-list-link');
  if (!epLinks || epLinks.length === 0) continue;

  // 1. 过滤跳链
  var isBlocked = false;
  for (var b = 0; b < blocked.length; b++) {
    if (rawName.toUpperCase().indexOf(blocked[b].toUpperCase()) !== -1) {
      isBlocked = true;
      break;
    }
  }
  if (isBlocked) continue;

  // 2. 权重分级：稳定原画 > 4K超清 > 优质极速 > 备用专线
  var priority = 10;
  var displayName = rawName;
  if (rawName.indexOf('稳定') !== -1) {
    displayName = '🎬 稳定原画线 (1080P超清·推荐)';
    priority = 100; // 锁定 4042kbps 蓝光原画排第一
  } else if (rawName.indexOf('4K') !== -1) {
    displayName = '✨ ' + rawName + ' (超高清专线)';
    priority = 90;
  } else if (rawName.indexOf('优质') !== -1) {
    displayName = '⚡ 优质极速线 (低延迟秒播)';
    priority = 80;
  } else if (rawName.indexOf('备用') !== -1) {
    displayName = '🛡️ 备用专线 (防卡顿)';
    priority = 60;
  } else {
    displayName = '📺 ' + rawName;
    priority = 50;
  }

  validLines.push({ title: displayName, priority: priority, epLinks: epLinks });
}

// 3. 严格按最高画质优先降序排序
validLines.sort(function(a, b) { return b.priority - a.priority; });
```

---

## 五、DDP 全网聚合弹幕引擎集成规范 (`danmaku.weeblify.app`)

### 1. 架构定位
* **官方 API 瓶颈**：弹弹play 官方接口（`api.dandanplay.net`）具有严格的开发者凭据签名认证机制，公共凭据在多客户端高并发下极易触发 **HTTP 429 请求过于频繁** 导致弹幕彻底瘫痪；
* **Weeblify 镜像优势**：`https://api.danmaku.weeblify.app` 是专门面向海外与第三方播放器的高可用 DDP 协议代理，自带全球缓存与免签调用能力。

### 2. 双擎热备协同协议
在 DeepCloud 主进程 `dandanplay.js` 中实现：
1. **Weeblify 镜像优先**：默认无需用户配置 AppId，自动将请求代理至 `https://api.danmaku.weeblify.app/ddp/v1?path=...`；
2. **官方签名降级**：若镜像请求遭遇网络超时（设置 15 秒宽松超时防止 1.2MB+ 弹幕误杀），平滑回退至官方签名通道；
3. **429 限流自愈**：若官方通道遭遇 429 限流，触发 60 秒熔断保护，期间所有请求 100% 自动分流由 Weeblify 镜像接管，确保用户播放任何番剧都有海量弹幕。
