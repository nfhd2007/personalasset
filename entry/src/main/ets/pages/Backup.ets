import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileShare, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { promptAction, router, window } from '@kit.ArkUI';
import { DBManager } from '../data/DBManager';
import { BackupManager, LocalBackup, RestoreStat } from '../data/Backup';

/**
 * 备份页：导出到文件（用户自己挑位置，比如「下载」）、沙箱自动快照、从文件恢复。
 */
@Entry
@Component
struct BackupPage {
  @State locals: LocalBackup[] = [];
  @State busy: boolean = false;
  @State message: string = '';
  @State topInset: number = 0;
  @State lastExport: number = 0;

  aboutToAppear(): void {
    this.measureSafeArea();
  }

  onPageShow(): void {
    this.load();
  }

  measureSafeArea(): void {
    window.getLastWindow(this.getUIContext().getHostContext() as common.Context).then((win: window.Window) => {
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(area.topRect.height);
    }).catch(() => {
      this.topInset = 0;
    });
  }

  async load(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    this.locals = BackupManager.list(ctx).sort((a: LocalBackup, b: LocalBackup) => b.mtime - a.mtime);
    const t = await DBManager.getPref('last_export_at');
    this.lastExport = t === '' ? 0 : Number.parseInt(t, 10);
  }

  /** 顶部「上次导出到手机外」的提示文案 */
  exportHint(): string {
    if (this.lastExport <= 0) {
      return '还没导出到手机外过。沙箱快照会随卸载一起消失，建议先导出一次。';
    }
    const days = Math.floor((Date.now() - this.lastExport) / 86400000);
    if (days <= 0) {
      return '今天已经导出过，暂时不用重复。';
    }
    return days >= 7
      ? `上次导出到手机外 ${days} 天前，太久了，建议再导一次。`
      : `上次导出到手机外 ${days} 天前。`;
  }

  exportHintColor(): string {
    if (this.lastExport <= 0) {
      return '#E5484D';
    }
    const days = Math.floor((Date.now() - this.lastExport) / 86400000);
    return days >= 7 ? '#E5484D' : '#6B7280';
  }

  /** 把文本写进已经授权的 uri */
  private writeUri(uri: string, text: string): void {
    const f = fs.openSync(uri, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(f.fd, text);
    fs.closeSync(f);
  }

  /** 上次保存的位置还有效吗 */
  private async uriStillOk(uri: string): Promise<boolean> {
    try {
      const r = await fileShare.checkPersistentPermission([{
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
      }]);
      return r.length > 0 && r[0];
    } catch (err) {
      return false;
    }
  }

  /**
   * 一键导出：第一次选好位置后记住，之后直接覆盖同一个文件，不再弹选择器。
   * 记忆失效（换了手机、清了授权）时退回系统保存框。
   */
  async exportOneClick(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const text = await BackupManager.buildText();
      const saved = await DBManager.getPref('backup_export_uri');
      if (saved !== '' && await this.uriStillOk(saved)) {
        // checkPersistentPermission 有时仍返回可用，但重装后实际 open 会失败，
        // 这里必须再兜一层：写不进去就丢掉记住的位置，退回系统保存框。
        try {
          this.writeUri(saved, text);
          await DBManager.setPref('last_export_at', Date.now().toString());
          this.lastExport = Date.now();
          this.message = '已覆盖更新：个人资产备份_latest.json';
          this.getUIContext().getPromptAction().showToast({ message: '备份已更新' });
          return;
        } catch (writeErr) {
          await DBManager.setPref('backup_export_uri', '');
        }
      }

      const opt = new picker.DocumentSaveOptions();
      opt.newFileNames = ['个人资产备份_latest.json'];
      opt.fileSuffixChoices = ['.json'];
      const dp = new picker.DocumentViewPicker(ctx);
      const uris = await dp.save(opt);
      if (uris === undefined || uris.length === 0) {
        this.message = '没有选择保存位置';
        return;
      }
      this.writeUri(uris[0], text);
      try {
        await fileShare.persistPermission([{
          uri: uris[0],
          operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
        }]);
        await DBManager.setPref('backup_export_uri', uris[0]);
        this.message = '已保存并记住位置，以后一键覆盖';
      } catch (err) {
        this.message = '已保存，但这个位置没能长期记住，下次还会弹选择框';
      }
      await DBManager.setPref('last_export_at', Date.now().toString());
      this.lastExport = Date.now();
      this.getUIContext().getPromptAction().showToast({ message: '备份已导出' });
    } catch (err) {
      const e = err as Error;
      this.message = `导出失败：${e.message}`;
    } finally {
      this.busy = false;
    }
  }

  sizeText(bytes: number): string {
    if (bytes < 1024) {
      return `${bytes} B`;
    }
    return `${(bytes / 1024).toFixed(1)} KB`;
  }

  timeText(ms: number): string {
    const d = new Date(ms);
    const p = (n: number): string => n.toString().padStart(2, '0');
    return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
  }

  /** 另存为一份带日期的新文件（不受一键位置限制） */
  async exportToFile(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.message = '正在生成备份…';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const text = await BackupManager.buildText();
      const d = new Date();
      const p = (n: number): string => n.toString().padStart(2, '0');
      const name = `个人资产备份_${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}_${p(d.getHours())}${p(d.getMinutes())}.json`;

      const opt = new picker.DocumentSaveOptions();
      opt.newFileNames = [name];
      opt.fileSuffixChoices = ['.json'];
      const dp = new picker.DocumentViewPicker(ctx);
      const uris = await dp.save(opt);
      if (uris === undefined || uris.length === 0) {
        this.message = '没有选择保存位置';
        return;
      }
      this.writeUri(uris[0], text);
      await DBManager.setPref('last_export_at', Date.now().toString());
      this.lastExport = Date.now();
      this.message = `已另存为：${name}`;
      this.getUIContext().getPromptAction().showToast({ message: '备份已导出' });
    } catch (err) {
      const e = err as Error;
      this.message = `导出失败：${e.message}`;
    } finally {
      this.busy = false;
    }
  }

  async snapshotNow(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const name = await BackupManager.snapshotToDisk(ctx);
      await this.load();
      this.message = `已生成本地快照：${name}`;
    } catch (err) {
      const e = err as Error;
      this.message = `快照失败：${e.message}`;
    } finally {
      this.busy = false;
    }
  }

  async restoreFromLocal(name: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.message = '正在恢复…';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const safe = await BackupManager.snapshotBeforeRestore(ctx);
      const text = BackupManager.readLocal(ctx, name);
      const stat: RestoreStat = await BackupManager.restore(text);
      this.message = `已恢复：${stat.txns} 笔流水、${stat.accounts} 个账户；恢复前那份存在 ${safe}`;
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: '恢复完成' });
    } catch (err) {
      const e = err as Error;
      this.message = `恢复失败：${e.message}`;
    } finally {
      this.busy = false;
    }
  }

  async restoreFromFile(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const opt = new picker.DocumentSelectOptions();
      opt.maxSelectNumber = 1;
      opt.fileSuffixFilters = ['.json'];
      const dp = new picker.DocumentViewPicker(ctx);
      const uris = await dp.select(opt);
      if (uris === undefined || uris.length === 0) {
        this.message = '没有选择文件';
        return;
      }
      const f = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const st = fs.statSync(uris[0]);
      const buf = new ArrayBuffer(st.size);
      fs.readSync(f.fd, buf);
      fs.closeSync(f);
      const text = new util.TextDecoder().decodeToString(new Uint8Array(buf));
      const safe = await BackupManager.snapshotBeforeRestore(ctx);
      const stat: RestoreStat = await BackupManager.restore(text);
      this.message = `已从文件恢复：${stat.txns} 笔流水；恢复前那份存在 ${safe}`;
      await this.load();
    } catch (err) {
      const e = err as Error;
      this.message = `恢复失败：${e.message}`;
    } finally {
      this.busy = false;
    }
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
        Text('备份与恢复')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('    ').fontSize(15)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 + this.topInset, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 10 }) {
            Text(this.message === '' ? this.exportHint() : this.message)
              .fontSize(12)
              .fontColor(this.message === '' ? this.exportHintColor() : '#6B7280')
              .width('100%')
            Button(this.busy ? '处理中…' : '一键备份（覆盖「个人资产备份_latest.json」）')
              .width('100%')
              .height(44)
              .backgroundColor('#2563EB')
              .enabled(!this.busy)
              .onClick(() => {
                this.exportOneClick();
              })
            Button('另存为一份带日期的新文件')
              .width('100%')
              .height(42)
              .fontSize(14)
              .backgroundColor('#E8EDF7')
              .fontColor('#2563EB')
              .enabled(!this.busy)
              .onClick(() => {
                this.exportToFile();
              })
            Button('立即生成一份本地快照')
              .width('100%')
              .height(42)
              .fontSize(14)
              .backgroundColor('#12A150')
              .enabled(!this.busy)
              .onClick(() => {
                this.snapshotNow();
              })
            Text('第一次点「一键备份」会让你选个保存位置（选「下载」），之后就直接覆盖那份，不再弹框。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          Column() {
            Text(`本机快照（自动保留最近 7 份）`)
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .width('100%')
              .padding({ bottom: 6 })

            if (this.locals.length === 0) {
              Text('还没有本机快照')
                .fontSize(13)
                .fontColor('#9CA3AF')
                .width('100%')
                .padding({ top: 12, bottom: 12 })
            } else {
              ForEach(this.locals, (item: LocalBackup) => {
                Row({ space: 10 }) {
                  Column({ space: 3 }) {
                    Text(item.name)
                      .fontSize(13)
                      .fontColor('#1F2937')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${this.timeText(item.mtime)} · ${this.sizeText(item.size)}`)
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Text('恢复')
                    .fontSize(13)
                    .fontColor('#E5484D')
                    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                    .onClick(() => {
                      this.restoreFromLocal(item.name);
                    })
                }
                .width('100%')
                .padding({ top: 10, bottom: 10 })
              }, (item: LocalBackup) => item.name)
            }
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          Column({ space: 8 }) {
            Text('从备份文件恢复')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .width('100%')
            Text('会先清空当前数据再整份写入，适合换机或数据被改坏时用')
              .fontSize(12)
              .fontColor('#9CA3AF')
              .width('100%')
            Button('选择备份文件（.json）')
              .width('100%')
              .height(42)
              .fontSize(14)
              .backgroundColor('#4B5563')
              .enabled(!this.busy)
              .onClick(() => {
                this.restoreFromFile();
              })
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          Column() {
            Text('说明')
              .fontSize(13)
              .fontColor('#6B7280')
              .width('100%')
              .padding({ bottom: 4 })
            Text('· 备份是 JSON 全量数据：账户、分类、流水、转账、校准记录、预算都在里面\n' +
              '· 「一键备份」第一次选好位置（选「下载」）后记住，以后直接覆盖那份，不再弹框\n' +
              '· 沙箱快照只在本机，App 卸载会跟着消失，真正保险的是导出到电脑/网盘\n' +
              '· 每次恢复前都会自动存一份 before_restore 快照，误点恢复也能退回来\n' +
              '· 系统云备份要在应用市场上架后才能开，调试版暂时没法用华为云')
              .fontSize(12)
              .fontColor('#9CA3AF')
              .width('100%')
              .lineHeight(20)
          }
          .width('100%')
          .padding(16)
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
