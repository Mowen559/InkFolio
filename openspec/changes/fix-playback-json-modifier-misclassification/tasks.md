# 实施任务清单

- [x] 1. 在 `ScriptActionParser` 中实现平衡括号 JSON 切片与修饰符边界解析，消除带修饰符 JSON 误入 QuickJS eval 的路径
- [x] 2. 在 `PlaybackPayloadParser` 与 `ActionMediaParser` 复用 JSON 切片解析并完善外层 `#isMusic=true#`/`#isVideo=true#` 与 Header 后缀继承
- [x] 3. 在 `AudioService._loadLyricSource` 中支持 `hiker://files/` 沙箱歌词路径读取
- [x] 4. 在 `test/features/multi_url_playback_payload_test.dart` 补充回归测试并完成全量验证
