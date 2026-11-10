import { FlutterPage } from '@ohos/flutter_ohos';

/**
 * 纯血鸿蒙 ArkUI 界面宿主，挂载 Flutter 原生渲染视图
 */
@Entry
@Component
struct Index {
  build() {
    Column() {
      FlutterPage({
        viewId: "deepcloud_main_view"
      })
    }
    .width('100%')
    .height('100%')
  }
}
