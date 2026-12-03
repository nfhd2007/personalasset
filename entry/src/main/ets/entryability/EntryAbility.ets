import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { DBManager } from '../data/DBManager';
import { BackupManager } from '../data/Backup';
import { ShareInbox } from '../data/ShareInbox';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    // 桌面卡片/长按快捷方式点进来
    if (this.wantAuto(want)) {
      ShareInbox.requestAuto();
    }
    // 从别的应用分享进来时先收下内容，页面起来后再跳识别页
    ShareInbox.capture(want);
    DBManager.init(this.context)
      .then(() => {
        hilog.info(DOMAIN, 'testTag', 'DB init ok');
        // 冷启动先把今天的净资产记进快照表（曲线用）
        return DBManager.writeDailySnapshot();
      })
      .then(() => {
        // 每次冷启动留一份当日备份（同一天只覆盖最新那份）
        return BackupManager.autoSnapshot(this.context);
      })
      .catch((err: Error) => {
        hilog.error(DOMAIN, 'testTag', 'DB init failed: %{public}s', err.message);
      });
  }

  /** 应用已在前台/后台时又收到分享 */
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onNewWant');
    if (this.wantAuto(want)) {
      ShareInbox.requestAuto();
    }
    ShareInbox.capture(want);
  }

  /**
   * 判断这次启动是不是「桌面卡片/长按快捷方式」来的。
   * 快捷方式把 parameters.target 直接放进 want；
   * 卡片的 router 事件会把 params 整个塞进 want.parameters.params（JSON 字符串）。
   */
  private wantAuto(want: Want): boolean {
    if (want === undefined || want === null) {
      return false;
    }
    const ps = want.parameters;
    if (ps === undefined || ps === null) {
      return false;
    }
    const t = ps['target'];
    if (t !== undefined && t !== null && String(t) === 'autobook') {
      return true;
    }
    const raw = ps['params'];
    if (raw !== undefined && raw !== null) {
      try {
        const obj = JSON.parse(String(raw)) as Record<string, Object>;
        const t2 = obj['target'];
        if (t2 !== undefined && t2 !== null && String(t2) === 'autobook') {
          return true;
        }
      } catch (err) {
        return false;
      }
    }
    return false;
  }

  onDestroy(): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });

    try {
      // 跟着系统的深色/浅色会把状态栏、弹窗、日期选择器拖成黑色，
      // 这套界面本身是全浅色设计，统一锁浅色更稳。
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }

    // 窗口底色和状态栏/导航条底色对齐页面灰，否则系统区域会露出黑边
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
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
  }
}
