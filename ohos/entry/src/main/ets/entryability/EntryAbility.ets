import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import Want from '@ohos.app.ability.Want';
import AbilityConstant from '@ohos.app.ability.AbilityConstant';
import window from '@ohos.window';

/**
 * 纯血鸿蒙 (HarmonyOS NEXT) Flutter 主 UIAbility 入口
 * 支持多终端形态（手机、平板、智慧屏 TV）沉浸式窗口与软硬件加速渲染
 */
export default class EntryAbility extends FlutterAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    super.onCreate(want, launchParam);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    super.onWindowStageCreate(windowStage);
    
    // 设置全屏沉浸式体验
    let windowClass: window.Window = windowStage.getMainWindowSync();
    try {
      windowClass.setWindowLayoutFullScreen(true);
    } catch (err) {
      console.error(`Failed to set full screen: ${JSON.stringify(err)}`);
    }
  }

  configureFlutterEngine(flutterEngine: FlutterEngine): void {
    super.configureFlutterEngine(flutterEngine);
  }
}
