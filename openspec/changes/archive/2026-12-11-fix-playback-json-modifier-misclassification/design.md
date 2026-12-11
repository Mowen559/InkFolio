# 技术设计: 带海阔修饰符的 JSON 播放载荷识别、拆包与歌词路径映射

## 1. 平衡括号 JSON 切片与修饰符边界解析

为避免正则贪婪匹配破坏 URL 或歌词内含的 `#` / `;` 字符，提取统一纯函数 `ScriptActionParser.extractJsonPayload(String rawText)`：
1. 若存在前导 `#...#` 修饰符，先记录或跳过前导标记。
2. 仅当主体以 `{` 或 `[` 开头时，线性扫描括号层级（跳过双引号字符串及 `\` 转义）。
3. 当配平闭合 `}` 或 `]` 后，截取 `jsonSlice` 与尾部 `tail`：
   - 验证 `tail` 仅为空串、连续 `#...#` 修饰符或 `;` / `@` 开头的海阔 Header 后缀；
   - 对 `jsonSlice` 执行 `jsonDecode`，仅当结果严格为 `Map` 或 `List` 时返回 `(jsonValue, jsonSlice, suffix)`；否则返回 `null`，保证 `{ var a = 1; }` 等合法 JS 代码块依然走脚本路径。

## 2. 播放载荷解析与外层标记继承

- `PlaybackPayloadParser.parsePlaybackPayload` 与 `ActionMediaParser.parsePlaybackPayload` 复用上述切片结果完成 JSON 解码，并在 `tail` 包含 `;{...}` 请求头后缀时补充合并为条目初始 Header。
- `parseMediaNavigation` 当内部 `entries` 首项无显式扩展名/标记时，回退检测外层 `url` 中的 `#isVideo...#` 与 `#isMusic=true#` / `#isAudio#` 标记，再回退到 `preferAudio`。

## 3. 沙箱 `hiker://files/` 歌词直读

- `AudioService._loadLyricSource` 新增对 `hiker://files/` 前缀的判断：调用 `EngineFileSystemBridge.resolveReadableHikerFile(trimmed)`（回退 `resolveHikerFile(trimmed)`）定位本地文件并异步读取 LRC 内容。
