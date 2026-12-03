import { common } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { DBManager } from '../data/DBManager';
import { AutoBook, AutoConfig } from '../data/AutoBook';

/**
 * 自动记账设置页。
 *
 * 鸿蒙不给三方应用读屏，所以这里没有「悬浮球」，入口换成了三种：
 * 别的应用分享过来、复制后回来粘贴、截屏后选图本地 OCR。
 * 页面结构照用户给的那张参考图：总开关 / 识别引擎二选一 / 识别规则条数。
 */
@Entry
@Component
struct AutoBookPage {
  @State autoOn: boolean = true;
  @State engine: string = 'local';
  @State ruleCount: number = 0;
  @State cloudUrl: string = '';
  @State cloudKey: string = '';
  @State cloudModel: string = '';
  @State savingCloud: boolean = false;
  @State pickerBusy: boolean = false;
  @State topInset: number = 0;
  @State toast: string = '';

  aboutToAppear(): void {
    window.getLastWindow(this.getUIContext().getHostContext() as common.Context).then((win: window.Window) => {
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(area.topRect.height);
    }).catch(() => {
      this.topInset = 0;
    });
    this.load();
  }

  async load(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    const cfg: AutoConfig = await AutoBook.loadConfig();
    this.autoOn = cfg.enabled;
    this.engine = cfg.engine;
    this.cloudUrl = cfg.cloudUrl;
    this.cloudKey = cfg.cloudKey;
    this.cloudModel = cfg.cloudModel;
    this.ruleCount = await AutoBook.ruleCount();
  }

  async toggleOn(on: boolean): Promise<void> {
    this.autoOn = on;
    await AutoBook.saveEnabled(on);
  }

  async pickEngine(engine: string): Promise<void> {
    this.engine = engine;
    await AutoBook.saveEngine(engine);
  }

  async saveCloudCfg(): Promise<void> {
    if (this.savingCloud) {
      return;
    }
    this.savingCloud = true;
    await AutoBook.saveCloud(this.cloudUrl, this.cloudKey, this.cloudModel);
    this.savingCloud = false;
    this.getUIContext().getPromptAction().showToast({ message: '云端模型配置已保存' });
  }

  /** 剪贴板里的账单文字 */
  async fromClipboard(): Promise<void> {
    if (this.pickerBusy) {
      return;
    }
    this.pickerBusy = true;
    try {
      const sys = pasteboard.getSystemPasteboard();
      const has = await sys.hasData();
      if (!has) {
        this.getUIContext().getPromptAction().showToast({ message: '剪贴板是空的' });
        return;
      }
      const data = await sys.getData();
      const text = data.getPrimaryText();
      if (text === undefined || text.trim() === '') {
        this.getUIContext().getPromptAction().showToast({ message: '剪贴板里没有文字' });
        return;
      }
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/AutoCapture',
        params: { text: text, imageUri: '' }
      }).catch(() => {
      });
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: '读剪贴板失败' });
    } finally {
      this.pickerBusy = false;
    }
  }

  /** 选一张截图，交给识别页做本地 OCR */
  async fromImage(): Promise<void> {
    if (this.pickerBusy) {
      return;
    }
    this.pickerBusy = true;
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const picker = new photoAccessHelper.PhotoViewPicker();
      const res = await picker.select(options);
      if (res.photoUris === undefined || res.photoUris.length === 0) {
        return;
      }
      this.getUIContext().getRouter().pushUrl({
        url: 'pages/AutoCapture',
        params: { text: '', imageUri: res.photoUris[0] }
      }).catch(() => {
      });
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: '选图失败' });
    } finally {
      this.pickerBusy = false;
    }
  }

  @Builder
  radio(on: boolean) {
    Stack() {
      if (on) {
        Text('✓').fontSize(15).fontColor(Color.White).fontWeight(FontWeight.Medium)
      }
    }
    .width(26)
    .height(26)
    .borderRadius(13)
    .backgroundColor(on ? '#2563EB' : Color.Transparent)
    .border({ width: on ? 0 : 1.5, color: '#C9CDD3' })
  }

  @Builder
  engineRow(title: string, subtitle: string, tag: string, key: string) {
    Row({ space: 12 }) {
      Column({ space: 5 }) {
        Row({ space: 8 }) {
          Text(title).fontSize(17).fontColor('#1F2937').fontWeight(FontWeight.Medium)
          if (tag !== '') {
            Text(tag)
              .fontSize(11)
              .fontColor('#6B7280')
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .backgroundColor('#F2F3F5')
              .borderRadius(4)
          }
        }
        Text(subtitle).fontSize(13).fontColor('#9CA3AF')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      this.radio(this.engine === key)
    }
    .width('100%')
    .padding({ top: 14, bottom: 14 })
    .onClick(() => {
      this.pickEngine(key);
    })
  }

  @Builder
  methodRow(icon: string, title: string, desc: string, action: () => void) {
    Row({ space: 10 }) {
      Text(icon).fontSize(20).width(28).textAlign(TextAlign.Center)
      Column({ space: 3 }) {
        Text(title).fontSize(15).fontColor('#1F2937')
        Text(desc).fontSize(12).fontColor('#9CA3AF')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text('›').fontSize(16).fontColor('#C9CDD3')
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
    .onClick(action)
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button('‹ 返回')
          .type(ButtonType.Normal)
          .fontSize(15)
          .fontColor('#2563EB')
          .backgroundColor(Color.Transparent)
          .padding({ left: 6, right: 10, top: 8, bottom: 8 })
          .onClick(() => {
            this.getUIContext().getRouter().back();
          })
        Text('自动记账')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Button('周期账单 ›')
          .type(ButtonType.Normal)
          .fontSize(12)
          .fontColor('#2563EB')
          .backgroundColor('#EEF2FF')
          .borderRadius(14)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Recurring' });
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 + this.topInset, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          // 总开关
          Column({ space: 8 }) {
            Row() {
              Text('开启自动记账')
                .fontSize(17)
                .fontWeight(FontWeight.Medium)
                .fontColor('#1F2937')
                .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.autoOn })
                .selectedColor('#2563EB')
                .onChange((isOn: boolean) => {
                  this.toggleOn(isOn);
                })
            }
            .width('100%')

            Text('别的应用把账单分享给「个人资产」，或在下面选文字/截图，自动认出金额和商户。')
              .fontSize(13)
              .fontColor('#9CA3AF')
              .width('100%')
              .lineHeight(20)
          }
          .width('100%')
          .padding(18)
          .borderRadius(16)
          .backgroundColor(Color.White)

          // 识别引擎
          Column() {
            Text('识别引擎')
              .fontSize(13)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding({ top: 16, bottom: 2 })

            Column() {
              this.engineRow('本地规则', '本机解析，不联网。', '默认', 'local')
              Divider().color('#F0F1F3').margin({ left: 0, right: 0 })
              this.engineRow('云端模型', '把页面上的文字发给你配置的模型来认。', '', 'cloud')
            }
            .width('100%')

            if (this.engine === 'cloud') {
              Column({ space: 10 }) {
                TextInput({ text: this.cloudUrl, placeholder: '接口地址，例如 https://api.xxx.com/v1' })
                  .fontSize(13)
                  .height(42)
                  .backgroundColor('#F5F6F8')
                  .onChange((v: string) => {
                    this.cloudUrl = v;
                  })
                TextInput({ text: this.cloudKey, placeholder: 'API Key' })
                  .fontSize(13)
                  .height(42)
                  .type(InputType.Password)
                  .backgroundColor('#F5F6F8')
                  .onChange((v: string) => {
                    this.cloudKey = v;
                  })
                TextInput({ text: this.cloudModel, placeholder: '模型名，例如 gpt-4o-mini' })
                  .fontSize(13)
                  .height(42)
                  .backgroundColor('#F5F6F8')
                  .onChange((v: string) => {
                    this.cloudModel = v;
                  })
                Row({ space: 8 }) {
                  Text('Key 只存在本机，不上传别处。')
                    .fontSize(11)
                    .fontColor('#9CA3AF')
                    .layoutWeight(1)
                  Button(this.savingCloud ? '保存中…' : '保存配置')
                    .fontSize(13)
                    .height(34)
                    .padding({ left: 16, right: 16 })
                    .backgroundColor('#2563EB')
                    .onClick(() => {
                      this.saveCloudCfg();
                    })
                }
                .width('100%')
              }
              .width('100%')
              .padding({ top: 12 })
            }
          }
          .width('100%')
          .padding(18)
          .borderRadius(16)
          .backgroundColor(Color.White)

          // 识别规则
          Row() {
            Text('识别规则')
              .fontSize(17)
              .fontColor('#1F2937')
              .layoutWeight(1)
            Text(`${this.ruleCount} 条`)
              .fontSize(14)
              .fontColor('#9CA3AF')
            Text('›')
              .fontSize(16)
              .fontColor('#C9CDD3')
              .margin({ left: 4 })
          }
          .width('100%')
          .padding(18)
          .borderRadius(16)
          .backgroundColor(Color.White)
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/AutoRules' });
          })

          // 三种入口
          Column() {
            Text('怎么把账单送进来')
              .fontSize(13)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding({ bottom: 2 })
            Divider().color('#F0F1F3')
            this.methodRow('⤴', '分享账单过来', '在支付宝/微信账单页长按选中文字或截图，分享给本应用', () => {
              this.getUIContext().getPromptAction().showToast({ message: '去账单页长按分享，选中「个人资产」' });
            })
            Divider().color('#F0F1F3')
            this.methodRow('📋', '从剪贴板识别', '先复制账单文字，点这里直接解析', () => {
              this.fromClipboard();
            })
            Divider().color('#F0F1F3')
            this.methodRow('🖼', '选一张截图识别', '截屏后在相册里选这张图，本机 OCR 出字再解析', () => {
              this.fromImage();
            })
          }
          .width('100%')
          .padding(18)
          .borderRadius(16)
          .backgroundColor(Color.White)

          Column({ space: 4 }) {
            Text('为什么没有悬浮球')
              .fontSize(13)
              .fontColor('#6B7280')
              .width('100%')
            Text('纯血鸿蒙的系统权限只对读屏类应用开放，第三方应用读不到别的应用界面上的文字，' +
              '也建不了系统级悬浮窗。所以这里用「分享 / 复制 / 截图」三种方式代替，效果一样，还不用给敏感权限。')
              .fontSize(12)
              .fontColor('#9CA3AF')
              .width('100%')
              .lineHeight(19)
          }
          .width('100%')
          .padding(18)
          .borderRadius(16)
          .backgroundColor(Color.White)
        }
        .padding({ left: 14, right: 14, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
