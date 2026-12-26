class UiAssetGuide {
  static const markdown = '''
# UI 资产目录（ui-assets-v1）

先 list_host_capabilities(category="ui_assets",query="海报",assetKind="block")，再按 assetId 获取精确详情；复制对应 v1/v2 示例后绑定已有数据和动作。未知 ID 返回 ASSET_NOT_FOUND，不回退首个海报。

类型 component/block/icon/recipe，平台 web/electron/flutter-windows/android，输入 pointer/keyboard/remote。TV 视口不是 Android TV 实测。verifiedOnly=true 必须同时指定 platform/inputMode；无证据仍为 unverified。

列表默认20、最多50条，query最多200字，详情最多64KiB。nextCursor 绑定目录版本和筛选，ASSET_CURSOR_STALE 时从首页重新查询。参数 schemaCoverage 为 complete/partial/unrecorded，partial 不代表完整静态校验。

图标请按 examples.context 使用：hiker-image 是 hiker://images/ic_play，不是任意 DSL icon 参数。配方只改当前草稿 styleRecipe，不改编辑器全局主题。

contributes.uiAssets 可显式导出组合模板：[{"id":"notice","kind":"block","title":"提示区","template":{"id":"notice","type":"Text","props":{"text":"中立示例"}}}]。同包组合引用使用 {"type":"AssetRef","asset":"notice"}；安装启用后，其他 DeepApp 规则既可复制模板快照，也可在运行期通过 {"type":"BlockRef","props":{"block":"provider:<appId>:<block|component>:<localId>","props":{"text":"覆盖文本"}}} 直接动态引用（缺失或禁用时显示降级占位提示）。安装/启用/升级/卸载会刷新目录与运行期缓存。

导出最多64项/256KiB，单项64KiB，目录贡献最多512项；依赖深度16，展开节点512。禁止循环、缺失依赖、覆盖他方身份、执行函数和任意原生渲染代码。新原生控件需宿主或受支持插件升级。

预览复用实际宿主但中立数据不认证第三方站点、Android 或媒体解码。继续 validate_rule → test_rule_draft → preview_deep_app（查询 ACK）→ save_rule 的版本绑定流程；目录读取不等于已运行或已保存。私有 components 不因目录查询自动公开。
''';
  static Map<String, dynamic> data() => {
        'contract': 'ui-assets-v1',
        'resourceUri': 'deepcloud://docs/ui-asset-catalog',
        'guide': markdown
      };
}
