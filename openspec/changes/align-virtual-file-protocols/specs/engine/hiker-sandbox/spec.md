# Hiker Sandbox Capability

## ADDED Requirements

### Requirement: 虚拟文件协议全链路对齐 (hiker://files, downloadFile, fileSelect://, editFile://@js=)
The client sandbox and action router MUST consistently resolve `hiker://files/` across JS file APIs and native file editor dialogs, provide a working `downloadFile` bridge rather than a no-op stub, and support `fileSelect://` and `editFile://<path>@js=<callback>` callbacks with `input` and `MY_PATH` injected.

#### Scenario: 解析 fileSelect:// 与 editFile://@js= 协议
- **WHEN** a rule item has `url` set to `fileSelect://js:var p=String(input||""); return "toast://"+p;` or `editFile://hiker://files/conf.json@js=log(input)`
- **THEN** `HikerActionParser.parseNavigation` classifies them as `HikerNavKind.fileSelect` and `HikerNavKind.editFile` respectively with `callbackJs` populated
- **AND** `HikerActionParser.parseScriptAction` does not misclassify them as inline `@lazyRule` eval blocks.

#### Scenario: downloadFile 未被空桩覆盖且路径解析一致
- **WHEN** the QuickJS sandbox initializes storage and UI action scripts
- **THEN** `global.downloadFile` invokes the native download bridge instead of returning an empty no-op string
- **AND** `HikerFileEditorDialog` resolves `hiker://files/` using `EngineFileSystemBridge` so edited files match `readFile` / `writeFile`.
