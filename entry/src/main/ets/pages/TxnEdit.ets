import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { AccountRow, CategoryRow, Direction, TxnView } from '../data/Models';
import { DBManager } from '../data/DBManager';

/**
 * 单条流水编辑页：改日期 / 收支方向 / 金额 / 分类 / 账户 / 备注，或整笔删除。
 */
@Entry
@Component
struct TxnEdit {
  @State txnId: number = 0;
  @State dateStr: string = '';
  @State dir: string = Direction.OUT;
  @State amountText: string = '';
  @State noteText: string = '';
  @State catOptions: SelectOption[] = [{ value: '待归类' }];
  @State accOptions: SelectOption[] = [{ value: '未指定' }];
  @State catIndex: number = 0;
  @State accIndex: number = 0;
  @State catLabel: string = '待归类';
  @State accLabel: string = '未指定';
  @State peer: string = '';
  @State desc: string = '';
  @State isManual: boolean = false;
  @State topInset: number = 0;
  @State saving: boolean = false;
  private cats: CategoryRow[] = [];
  private accs: AccountRow[] = [];

  aboutToAppear(): void {
    const p = this.getUIContext().getRouter().getParams() as Record<string, Object>;
    if (p !== undefined && p !== null) {
      const raw = p['id'];
      if (raw !== undefined && raw !== null) {
        this.txnId = Number(raw);
      }
    }
    window.getLastWindow(this.getUIContext().getHostContext() as common.Context).then((win: window.Window) => {
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(area.topRect.height);
    }).catch(() => {
      this.topInset = 0;
    });
    this.init();
  }

  async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    this.cats = await DBManager.listCategories();
    this.accs = await DBManager.listAccounts();

    const catOpts: SelectOption[] = [{ value: '待归类' }];
    for (let i = 0; i < this.cats.length; i++) {
      catOpts.push({ value: this.cats[i].name });
    }
    this.catOptions = catOpts;
    const accOpts: SelectOption[] = [{ value: '未指定' }];
    for (let i = 0; i < this.accs.length; i++) {
      accOpts.push({ value: this.accs[i].name });
    }
    this.accOptions = accOpts;

    const t: TxnView | null = await DBManager.getTxn(this.txnId);
    if (t === null) {
      return;
    }
    this.dir = t.direction;
    this.dateStr = t.occurredDate;
    this.amountText = this.yuanText(t.amountCents);
    this.noteText = t.note;
    this.peer = t.peer !== '' ? t.peer : t.desc;
    this.desc = t.desc;
    this.isManual = t.source === 'MANUAL' || t.source === 'AUTO';

    let ci = 0;
    for (let i = 0; i < this.cats.length; i++) {
      if (this.cats[i].name === t.categoryName) {
        ci = i + 1;
      }
    }
    this.catIndex = ci;
    this.catLabel = ci === 0 ? '待归类' : this.cats[ci - 1].name;

    let ai = 0;
    for (let i = 0; i < this.accs.length; i++) {
      if (this.accs[i].name === t.accountName) {
        ai = i + 1;
      }
    }
    this.accIndex = ai;
    this.accLabel = ai === 0 ? '未指定' : this.accs[ai - 1].name;
  }

  yuanText(cents: number): string {
    const abs = Math.abs(cents);
    const yuan = Math.floor(abs / 100);
    const fen = (abs % 100).toString().padStart(2, '0');
    return `${yuan}.${fen}`;
  }

  /** '12.5' / '¥12.50' → 1250；非法返回 -1 */
  parseCents(text: string): number {
    let s = text.trim();
    if (s.startsWith('¥')) {
      s = s.substring(1);
    }
    if (s === '' || !/^[0-9]+(\.[0-9]{1,2})?$/.test(s)) {
      return -1;
    }
    const v = Number.parseFloat(s);
    if (Number.isNaN(v) || v <= 0) {
      return -1;
    }
    return Math.round(v * 100);
  }

  dateValid(s: string): boolean {
    if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(s.trim())) {
      return false;
    }
    const parts = s.trim().split('-');
    const y = Number.parseInt(parts[0]);
    const m = Number.parseInt(parts[1]);
    const d = Number.parseInt(parts[2]);
    const dt = new Date(y, m - 1, d);
    return dt.getFullYear() === y && dt.getMonth() === m - 1 && dt.getDate() === d;
  }

  async save(): Promise<void> {
    if (this.saving) {
      return;
    }
    const cents = this.parseCents(this.amountText);
    if (cents <= 0) {
      this.getUIContext().getPromptAction().showToast({ message: '金额要大于 0' });
      return;
    }
    if (!this.dateValid(this.dateStr)) {
      this.getUIContext().getPromptAction().showToast({ message: '日期按 2026-01-31 这样填' });
      return;
    }
    this.saving = true;
    const catId = this.catIndex === 0 ? 0 : this.cats[this.catIndex - 1].id;
    const accId = this.accIndex === 0 ? 0 : this.accs[this.accIndex - 1].id;
    try {
      await DBManager.updateTxn(this.txnId, this.dateStr.trim(), this.dir, cents, catId, accId, this.noteText.trim());
    } catch (e) {
      this.saving = false;
      this.getUIContext().getPromptAction().showToast({ message: `保存失败：${JSON.stringify(e)}` });
      return;
    }
    this.saving = false;
    this.getUIContext().getPromptAction().showToast({ message: '已保存' });
    this.getUIContext().getRouter().back();
  }

  private pickDate(): void {
    const parts = this.dateStr.trim().split('-');
    let sel = new Date();
    if (parts.length === 3) {
      const y = Number.parseInt(parts[0]);
      const m = Number.parseInt(parts[1]);
      const d = Number.parseInt(parts[2]);
      if (y > 1900 && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        sel = new Date(y, m - 1, d);
      }
    }
    this.getUIContext().showDatePickerDialog({
      start: new Date(2000, 0, 1),
      end: new Date(2100, 11, 31),
      selected: sel,
      onDateAccept: (value: Date) => {
        const mm = value.getMonth() + 1;
        const dd = value.getDate();
        this.dateStr = `${value.getFullYear()}-${mm < 10 ? '0' : ''}${mm}-${dd < 10 ? '0' : ''}${dd}`;
      }
    });
  }

  private askDelete(): void {
    this.getUIContext().showAlertDialog({
      title: '删除这一笔？',
      message: '删掉后不能恢复。',
      primaryButton: {
        value: '取消',
        action: () => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#E5484D',
        action: () => {
          this.doDelete();
        }
      }
    });
  }

  async doDelete(): Promise<void> {
    try {
      await DBManager.deleteTxn(this.txnId);
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: `删除失败：${JSON.stringify(e)}` });
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message: '已删除' });
    this.getUIContext().getRouter().back();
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
        Text('编辑流水')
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
          // 对方 / 商品说明
          Column({ space: 4 }) {
            Text(this.peer !== '' ? this.peer : '（没有交易对方）')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .width('100%')
            if (this.desc !== '' && this.desc !== this.peer) {
              Text(this.desc)
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width('100%')
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(Color.White)
          .borderRadius(12)

          // 方向 + 金额
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Button('支出')
                .height(30)
                .fontSize(13)
                .padding({ left: 16, right: 16 })
                .backgroundColor(this.dir === Direction.OUT ? '#E5484D' : '#EDEEF0')
                .fontColor(this.dir === Direction.OUT ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.dir = Direction.OUT;
                })
              Button('收入')
                .height(30)
                .fontSize(13)
                .padding({ left: 16, right: 16 })
                .backgroundColor(this.dir === Direction.IN ? '#12A150' : '#EDEEF0')
                .fontColor(this.dir === Direction.IN ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.dir = Direction.IN;
                })
              Blank()
            }
            .width('100%')

            Row({ space: 6 }) {
              Text('¥')
                .fontSize(22)
                .fontColor('#1F2937')
              TextInput({ text: this.amountText, placeholder: '0.00' })
                .type(InputType.NUMBER_DECIMAL)
                .fontSize(24)
                .fontWeight(FontWeight.Medium)
                .backgroundColor(Color.Transparent)
                .padding(0)
                .height(46)
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.amountText = v;
                })
            }
            .width('100%')
            .border({ width: { bottom: 1 }, color: '#E5E7EB' })
          }
          .width('100%')
          .padding(16)
          .backgroundColor(Color.White)
          .borderRadius(12)
          .alignItems(HorizontalAlign.Start)

          // 日期 / 分类 / 账户 / 备注
          Column({ space: 14 }) {
            Row({ space: 10 }) {
              Text('日期')
                .fontSize(13)
                .fontColor('#6B7280')
                .width(40)
              Row({ space: 6 }) {
                Text(this.dateStr)
                  .fontSize(14)
                  .fontColor('#1F2937')
                  .layoutWeight(1)
                Text('›')
                  .fontSize(16)
                  .fontColor('#9CA3AF')
              }
              .height(38)
              .layoutWeight(1)
              .padding({ left: 12, right: 10 })
              .backgroundColor('#F3F4F6')
              .borderRadius(8)
              .onClick(() => {
                this.pickDate();
              })
            }
            .width('100%')

            Row({ space: 10 }) {
              Text('分类')
                .fontSize(13)
                .fontColor('#6B7280')
                .width(40)
              Select(this.catOptions)
                .height(38)
                .font({ size: 14 })
                .optionFont({ size: 14 })
                .selected(this.catIndex)
                .value(this.catLabel)
                .backgroundColor('#F3F4F6')
                .layoutWeight(1)
                .onSelect((index: number) => {
                  this.catIndex = index;
                  this.catLabel = index === 0 ? '待归类' : this.cats[index - 1].name;
                })
            }
            .width('100%')

            Row({ space: 10 }) {
              Text('账户')
                .fontSize(13)
                .fontColor('#6B7280')
                .width(40)
              Select(this.accOptions)
                .height(38)
                .font({ size: 14 })
                .optionFont({ size: 14 })
                .selected(this.accIndex)
                .value(this.accLabel)
                .backgroundColor('#F3F4F6')
                .layoutWeight(1)
                .onSelect((index: number) => {
                  this.accIndex = index;
                  this.accLabel = index === 0 ? '未指定' : this.accs[index - 1].name;
                })
            }
            .width('100%')

            Row({ space: 10 }) {
              Text('备注')
                .fontSize(13)
                .fontColor('#6B7280')
                .width(40)
              TextInput({ text: this.noteText, placeholder: '可空' })
                .fontSize(14)
                .height(38)
                .backgroundColor('#F3F4F6')
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.noteText = v;
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor(Color.White)
          .borderRadius(12)

          Text(this.isManual
            ? '这笔是手动或自动识别记的，改了金额或删掉会同时调整账户余额。'
            : '这笔来自账单导入，改金额只影响流水本身；账户余额请在首页手动校准。')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .width('100%')
            .padding({ left: 4, right: 4, bottom: 20 })
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 4 })
      }
      .layoutWeight(1)
      .width('100%')
      .align(Alignment.Top)

      Row({ space: 10 }) {
        Button('删除')
          .layoutWeight(1)
          .height(46)
          .fontSize(15)
          .type(ButtonType.Normal)
          .backgroundColor('#F3F4F6')
          .fontColor('#E5484D')
          .onClick(() => {
            this.askDelete();
          })
        Button(this.saving ? '保存中…' : '保存')
          .layoutWeight(2)
          .height(46)
          .fontSize(16)
          .backgroundColor('#2563EB')
          .fontColor(Color.White)
          .onClick(() => {
            this.save();
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: 14 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
