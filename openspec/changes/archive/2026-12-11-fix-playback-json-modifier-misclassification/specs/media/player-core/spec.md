# Media Player Core Capability

## ADDED Requirements

### Requirement: 修饰符拼接 JSON 播放载荷的路由识别与歌词路径解析

`ScriptActionParser` MUST 准确区分“真实 JS 代码块/闭包”与“尾部拼接了海阔修饰符（如 `#isMusic=true#`、`#isVideo=true#`、`#noHistory#`、`;{...}`）的 JSON 播放载荷”，严禁将 JSON 播放载荷送入 QuickJS `eval` 执行。`PlaybackPayloadParser`、`ActionMediaParser` 与 `AudioService` MUST 正确解包此类载荷中的线路 URL、外层音视频分类标记、请求头以及 `hiker://files/` 本地歌词路径。

#### Scenario: 带 #isMusic=true# 后缀的 JSON 音频载荷不被误判为 JS 代码

- **WHEN** 条目 `url` 为 `{"urls":["https://example.com/song?k=1"],"lyric":"hiker://files/cache/lrc_1.lrc"}#isMusic=true#`
- **THEN** `HikerActionParser.parseScriptAction` 返回 `null`
- **AND** `HikerActionParser.parseNavigation` 将其识别为 `HikerNavKind.audio`
- **AND** `HikerActionParser.parsePlaybackPayload` 正确提取音轨地址 `https://example.com/song?k=1` 与 `lyric` 字段。

#### Scenario: 音频播放器读取 hiker://files/ 缓存歌词文件

- **WHEN** 音轨 `source.lyric` 为已写入沙箱缓存目录的 `hiker://files/cache/lrc_1.lrc`
- **THEN** `AudioService` 将其映射为真实物理文件并加载解析 LRC 歌词文本，而非将路径字符串作为歌词正文展示。
