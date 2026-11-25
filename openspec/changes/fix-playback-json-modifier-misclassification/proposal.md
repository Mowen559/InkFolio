# 提案: 修复带海阔修饰符的 JSON 播放载荷被误判为 JS 代码触发 QuickJS 语法异常 (fix-playback-json-modifier-misclassification)

## 1. 为什么提出此变更 (Why)

在海阔视界规则中，音乐与视频播放条目经常将 JSON 多线路/歌词载荷与海阔修饰符后缀或请求头后缀拼接使用，例如：
- `{"urls":["https://example.com/song"],"lyric":"hiker://files/cache/xxx.lrc"}#isMusic=true#`
- `{"urls":["https://example.com/v.m3u8"]}#isVideo=true##noHistory#`
- `{"urls":["https://example.com/song"]};{Referer@https://example.com/}`

当前路由解析链存在三处断层：
1. **`ScriptActionParser.parseScriptAction` 误判**：剥离头部 `#...#` 后直接用 `isJsonPayload(cleanHead)` 整串做 `jsonDecode`，遇到尾部 `#isMusic=true#` 等修饰符时解码失败返回 `false`，随即命中 `cleanHead.startsWith('{')`（JS 闭包判定），将该播放载荷丢给 QuickJS `eval.call(global, ...)` 执行。QuickJS 将开头的 `{` 解析为语句块并在键名后的 `:` 处抛出 `SyntaxError: expecting ';'`（`at <input>:1`）。
2. **`PlaybackPayloadParser` / `ActionMediaParser` 尾部修饰符剥离缺失**：`parsePlaybackPayload` 直接对原始字符串执行 `jsonDecode`，无法解包带尾部 `#...#` 或 `;{...}` 的 JSON 播放载荷，且 `parseMediaNavigation` 未能在嵌套条目无明确扩展名时回退识别外层 `#isMusic=true#` / `#isVideo=true#` 标记。
3. **`AudioService._loadLyricSource` 未解析 `hiker://files/` 歌词路径**：当 JSON 载荷内 `lyric` 指向 `hiker://files/cache/...lrc` 时，未能映射到客户端沙箱物理文件读取，而是把路径字符串当成了歌词正文。

## 2. 变更内容 (What Changes)

1. 提取并共享平衡括号 JSON 载荷识别与修饰符剥离助手，正确剥离前缀 `#...#` 与后缀 `#...#` / `;{...}` 修饰符后再校验 JSON 载荷，彻底阻止 `ScriptActionParser.parseScriptAction` 将带修饰符的 JSON 播放载荷误判为 JS 代码执行。
2. 统一升级 `PlaybackPayloadParser` 与 `ActionMediaParser` 的 `parsePlaybackPayload`、`parseMediaNavigation`，支持解析带外层 `#...#` 及 `;{...}` 修饰符的 JSON 播放载荷并保留外层音视频标记与请求头。
3. 在 `AudioService._loadLyricSource` 中支持通过 `EngineFileSystemBridge.resolveReadableHikerFile` 解析 `hiker://files/` 沙箱歌词文件。
4. 在 `test/features/multi_url_playback_payload_test.dart` 中补充带 `#isMusic=true#`、`#isVideo=true#` 与 `hiker://files/` 歌词字段的 JSON 载荷回归测试。

## 3. 验收标准 (Acceptance Criteria)

1. `openspec validate` 校验 100% 通过；
2. `HikerActionParser.parseScriptAction` 对 `{"urls":["..."],"lyric":"..."}#isMusic=true#` 返回 `null`；`HikerActionParser.parseNavigation` 与 `parsePlaybackPayload` 正确识别为音频导航及完整线路/歌词信息；
3. `flutter analyze`、`flutter test` 及文件行数门禁（单文件 ≤ 500 行）全部通过。
