import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { ShareInbox } from '../data/ShareInbox';

const DOMAIN = 0x0000;

/**
 * 专门用来接收系统分享的 Ability。
 *
 * 为什么不复用 EntryAbility：EntryAbility 是桌面入口（带 entity.system.home），
 * 系统分享面板对「同时是桌面入口的 Ability」不展示，实测点不出「个人资产」。
 * 照着微信的做法单开一个只声明 sendData 的 Ability，面板里才认。
 *
 * 收到内容后直接开识别页，识别页从 ShareInbox 里把文字/图片取走。
 */
export default class ShareAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'ShareAbility onCreate');
    ShareInbox.capture(want);
  }

  /** 已经开着识别页时又来一次分享 */
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'ShareAbility onNewWant');
    ShareInbox.capture(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }

    try {
      const win = windowStage.getMainWindowSync();
      win.setWindowSystemBarProperties({
        statusBarColor: '#F5F6F8',
        statusBarContentColor: '#000000',
        navigationBarColor: '#F5F6F8',
        navigationBarContentColor: '#000000'
      });
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set system bar. Cause: %{public}s', JSON.stringify(err));
    }

    windowStage.loadContent('pages/AutoCapture', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
      }
    });
  }
}
