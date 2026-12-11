import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { AccountRow, TransferRow } from '../data/Models';
import { DBManager } from '../data/DBManager';

/**
 * 内部转账：把一笔钱从一个账户挪到另一个账户。
 * 只改两边账户余额，不写 txn、不进收支统计，净资产除手续费外不变。
 */
@Entry
@Component
struct Transfer {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State accounts: AccountRow[] = [];
  @State history: TransferRow[] = [];
  @State fromIndex: number = 0;
  @State toIndex: number = 1;
  @State amountText: string = '';
  @State feeText: string = '';
  @State noteText: string = '';
  @State busy: boolean = false;
  @State topInset: number = 0;

  aboutToAppear(): void {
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
    await this.reload();
  }

  async reload(): Promise<void> {
    const list = await DBManager.listAccounts();
    this.accounts = list;
    const n = list.length;
    if (n === 0) {
      this.fromIndex = 0;
      this.toIndex = 0;
    } else {
      if (this.fromIndex >= n) {
        this.fromIndex = 0;
      }
      if (n > 1 && this.fromIndex === this.toIndex) {
        this.toIndex = this.fromIndex === 0 ? 1 : 0;
      }
      if (this.toIndex >= n) {
        this.toIndex = n > 1 ? (this.fromIndex === 0 ? 1 : 0) : 0;
      }
    }
    this.history = await DBManager.listTransfers(8);
  }

  money(cents: number): string {
    if (this.hideAmount) {
      return '***';
    }
    const sign = cents < 0 ? '-' : '';
    const v = Math.abs(cents);
    return `${sign}¥${(v / 100).toFixed(2)}`;
  }

  yuanToCents(text: string): number {
    const t = text.trim();
    if (t === '') {
      return 0;
    }
    const f = Number.parseFloat(t);
    if (Number.isNaN(f)) {
      return 0;
    }
    return Math.round(f * 100);
  }

  toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2500 });
  }

  dateLabel(ms: number): string {
    const d = new Date(ms);
    const mm = (d.getMonth() + 1).toString().padStart(2, '0');
    const dd = d.getDate().toString().padStart(2, '0');
    return `${d.getFullYear()}-${mm}-${dd}`;
  }

  accOptions(): SelectOption[] {
    const opts: SelectOption[] = [];
    for (let i = 0; i < this.accounts.length; i++) {
      opts.push({ value: this.accounts[i].name });
    }
    return opts;
  }

  fromName(): string {
    if (this.accounts.length === 0) {
      return '选择转出账户';
    }
    const i = Math.min(this.fromIndex, this.accounts.length - 1);
    return this.accounts[i].name;
  }

  toName(): string {
    if (this.accounts.length === 0) {
      return '选择转入账户';
    }
    const i = Math.min(this.toIndex, this.accounts.length - 1);
    return this.accounts[i].name;
  }

  fromBalanceCents(): number {
    if (this.accounts.length === 0) {
      return 0;
    }
    const i = Math.min(this.fromIndex, this.accounts.length - 1);
    return this.accounts[i].balanceCents;
  }

  toBalanceCents(): number {
    if (this.accounts.length === 0) {
      return 0;
    }
    const i = Math.min(this.toIndex, this.accounts.length - 1);
    return this.accounts[i].balanceCents;
  }

  /** 「从」下面的提示：金额填了就顺带算出转出后余额 */
  fromHint(): string {
    const base = `当前余额 ${this.money(this.fromBalanceCents())}`;
    const amt = this.yuanToCents(this.amountText);
    if (amt <= 0) {
      return base;
    }
    const after = this.fromBalanceCents() - amt - this.yuanToCents(this.feeText);
    return `${base} · 转出后 ${this.money(after)}`;
  }

  /** 最近转账一行 */
  @Builder
  historyRow(t: TransferRow) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(`${t.fromName} → ${t.toName}`)
          .fontSize(13)
          .fontColor('#1F2937')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${this.dateLabel(t.occurredAt)}${t.note === '' ? '' : ' · ' + t.note}${t.feeCents > 0 ? ' · 手续费 ' + this.money(t.feeCents) : ''}`)
          .fontSize(11)
          .fontColor('#9CA3AF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.money(t.amountCents))
        .fontSize(13)
        .fontColor('#1F2937')

      Text('撤销')
        .fontSize(11)
        .fontColor('#E5484D')
        .onClick(() => {
          this.confirmUndo(t);
        })
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
  }

  confirmUndo(t: TransferRow): void {
    this.getUIContext().showAlertDialog({
      title: '撤销这笔转账',
      message: `${t.fromName} → ${t.toName}，${this.money(t.amountCents)}${t.feeCents > 0 ? '，手续费 ' + this.money(t.feeCents) : ''}。撤销后两边余额原路退回${t.feeCents > 0 ? '，手续费那笔支出也一起撤掉' : ''}。`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '撤销',
        fontColor: '#E5484D',
        action: () => {
          this.undo(t.id);
        }
      }
    });
  }

  async undo(id: number): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await DBManager.deleteTransfer(id);
      this.toast('已撤销，余额已退回');
      await this.reload();
    } catch (err) {
      const e = err as Error;
      this.toast(`撤销失败: ${e.message}`);
    }
    this.busy = false;
  }

  async submit(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.accounts.length < 2) {
      this.toast('至少要两个账户才能转账');
      return;
    }
    const fromId = this.accounts[Math.min(this.fromIndex, this.accounts.length - 1)].id;
    const toId = this.accounts[Math.min(this.toIndex, this.accounts.length - 1)].id;
    if (fromId === toId) {
      this.toast('转出和转入不能是同一个账户');
      return;
    }
    const amount = this.yuanToCents(this.amountText);
    if (amount <= 0) {
      this.toast('转账金额要大于 0');
      return;
    }
    const fee = this.yuanToCents(this.feeText);
    if (fee < 0) {
      this.toast('手续费不能是负数');
      return;
    }
    this.busy = true;
    try {
      await DBManager.addTransfer(fromId, toId, amount, fee, this.noteText.trim(), Date.now());
      this.toast(`已转账 ${this.money(amount)}`);
      this.amountText = '';
      this.feeText = '';
      this.noteText = '';
      await this.reload();
    } catch (err) {
      const e = err as Error;
      this.toast(`转账失败: ${e.message}`);
    }
    this.busy = false;
  }

  build() {
    Column() {
      Row() {
        Text('‹ 返回')
          .fontSize(15)
          .fontColor('#2563EB')
          .onClick(() => {
            this.getUIContext().getRouter().back();
          })
        Text('内部转账')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('')
          .fontSize(15)
          .width(56)
      }
      .width('100%')
      .height(48)
      .padding({ left: 14, right: 14 })

      Scroll() {
        Column({ space: 12 }) {
          // 从 → 到（下拉选择，一次看全所有账户）
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text('从')
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width(32)
              Select(this.accOptions())
                .selected(Math.min(this.fromIndex, Math.max(this.accounts.length - 1, 0)))
                .value(this.fromName())
                .layoutWeight(1)
                .height(44)
                .onSelect((index: number) => {
                  this.fromIndex = index;
                  if (this.toIndex === index && this.accounts.length > 1) {
                    this.toIndex = index === 0 ? 1 : 0;
                  }
                })
            }
            .width('100%')

            Text(this.fromHint())
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding({ left: 40 })

            Row({ space: 8 }) {
              Text('到')
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width(32)
              Select(this.accOptions())
                .selected(Math.min(this.toIndex, Math.max(this.accounts.length - 1, 0)))
                .value(this.toName())
                .layoutWeight(1)
                .height(44)
                .onSelect((index: number) => {
                  this.toIndex = index;
                  if (this.fromIndex === index && this.accounts.length > 1) {
                    this.fromIndex = index === 0 ? 1 : 0;
                  }
                })
            }
            .width('100%')

            Text(`当前余额 ${this.money(this.toBalanceCents())}`)
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding({ left: 40 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor(Color.White)
          .alignItems(HorizontalAlign.Start)

          // 金额
          Column({ space: 10 }) {
            Row({ space: 8 }) {
              Text('金额')
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width(48)
              TextInput({ text: this.amountText, placeholder: '0.00' })
                .type(InputType.NUMBER_DECIMAL)
                .height(44)
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.amountText = v;
                })
            }
            .width('100%')

            Row({ space: 8 }) {
              Text('手续费')
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width(48)
              TextInput({ text: this.feeText, placeholder: '可不填' })
                .type(InputType.NUMBER_DECIMAL)
                .height(44)
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.feeText = v;
                })
            }
            .width('100%')

            Row({ space: 8 }) {
              Text('备注')
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width(48)
              TextInput({ text: this.noteText, placeholder: '可不填' })
                .height(44)
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.noteText = v;
                })
            }
            .width('100%')

            Button(this.busy ? '处理中…' : '确认转账')
              .width('100%')
              .height(46)
              .fontSize(15)
              .enabled(!this.busy)
              .onClick(() => {
                this.submit();
              })

            Text('内部转账只在账户之间挪余额，本金不算收入也不算支出，净资产不变；手续费会作为一笔支出记进当月，撤销转账时一并撤掉。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor(Color.White)
          .alignItems(HorizontalAlign.Start)

          // 最近转账
          if (this.history.length > 0) {
            Column({ space: 2 }) {
              Row() {
                Text('最近转账')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#1F2937')
                  .layoutWeight(1)
                Text(`${this.history.length} 笔`)
                  .fontSize(11)
                  .fontColor('#9CA3AF')
              }
              .width('100%')
              .padding({ bottom: 4 })

              ForEach(this.history, (t: TransferRow) => {
                this.historyRow(t)
              }, (t: TransferRow) => `trh_${t.id}_${t.amountCents}_${t.fromName}_${t.toName}`)
            }
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor(Color.White)
            .alignItems(HorizontalAlign.Start)
          }
        }
        .padding({ left: 14, right: 14, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.topInset })
    .backgroundColor('#F5F6F8')
  }
}
