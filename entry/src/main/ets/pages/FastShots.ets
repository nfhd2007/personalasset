import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { DBManager } from '../data/DBManager';
import { AutoBook } from '../data/AutoBook';
import { QuickCapture } from '../data/QuickCapture';
import { ShotBank, ShotRef } from '../data/ShotBank';
import { Direction, ParsedBill } from '../data/Models';

/** 一张截图的处理结果 */
interface ShotRow {
  key: string;
  seq: string;
  status: string;   // done=已记 / dup=已记过 / pending=待确认 / fail=没认出
  dc: string;
  amountText: string;
  label: string;
  text: string;
}

/**
 * 极速记账：一次框几张截图，统一认完。
 * 方向、金额、账户、时间都对得上的直接记账；其余列出来点进去确认。
 */
@Entry
@Component
struct FastShotsPage {
  @State rows: ShotRow[] = [];
  // picking=相册开着；working=在认图。分开是为了相册取消后不把按钮永久锁死
  @State picking: boolean = false;
  @State working: boolean = false;
  @State started: boolean = false;
  @State message: string = '';
  @State doneCount: number = 0;
  @State pendingCount: number = 0;
  @State topInset: number = 0;

  aboutToAppear(): void {
    window.getLastWindow(this.getUIContext().getHostContext() as common.Context).then((win: window.Window) => {
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(area.topRect.height);
    }).catch(() => {
      this.topInset = 0;
    });
  }

  onPageShow(): void {
    // 从相册回来时选择器一定已经关了，这里把 picking 清掉兜底
    this.picking = false;
    // 进来直接把相册弹出来，省掉「先点一下再选」这一步；选过一次回来不重复弹
    if (!this.started) {
      this.started = true;
      this.openPicker();
    }
  }

  money(cents: number): string {
    const abs = Math.abs(cents);
    const yuan = Math.floor(abs / 100);
    const fen = (abs % 100).toString().padStart(2, '0');
    return `${yuan}.${fen}`;
  }

  /** 这单能不能不看人就记：方向有明确说法、账户认出来了、时间也读到了 */
  isHighConf(text: string, bill: ParsedBill): boolean {
    if (bill.amountCents <= 0 || bill.accountId <= 0 || bill.occurredAt <= 0) {
      return false;
    }
    const inHit = /收入|入账|已收款|收款到账|转入|退款|\+[¥￥]\s*\d/.test(text);
    const outHit = /支出|付款成功|支付成功|已支付|消费|转出|扣款|-[¥￥]\s*\d/.test(text);
    if (inHit === outHit) {
      return false;
    }
    if (inHit && bill.direction !== Direction.IN) {
      return false;
    }
    if (outHit && bill.direction !== Direction.OUT) {
      return false;
    }
    return true;
  }

  async openPicker(): Promise<void> {
    if (this.working || this.picking) {
      return;
    }
    this.picking = true;
    this.message = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await DBManager.init(ctx);
      const shots: ShotRef[] = await ShotBank.pickShots(9);
      if (shots.length === 0) {
        if (this.rows.length === 0) {
          this.message = '这次没选图。点下面的按钮，把最近的付款截图一次框进来就行。';
        }
        return;
      }
      this.picking = false;
      this.working = true;
      await this.recognize(shots);
    } catch (err) {
      const e = err as Error;
      this.message = `认图失败：${e.message}`;
    } finally {
      this.picking = false;
      this.working = false;
    }
  }

  async recognize(shots: ShotRef[]): Promise<void> {
    const list: ShotRow[] = [];
    let done = 0;
    let pending = 0;
    this.rows = [];
    this.doneCount = 0;
    this.pendingCount = 0;
    for (let i = 0; i < shots.length; i++) {
      const s = shots[i];
      const seq = `#${i + 1}`;
      if (await DBManager.isShotUsed(s.key)) {
        list.push({
          key: s.key, seq: seq, status: 'dup', dc: '', amountText: '', label: '这张之前认过了，跳过', text: ''
        });
        continue;
      }
      const text: string = await QuickCapture.ocr(s.uri);
      if (text.trim() === '') {
        list.push({
          key: s.key, seq: seq, status: 'fail', dc: '', amountText: '', label: '图里没读出文字', text: ''
        });
        await DBManager.markShotUsed(s.key, 0);
        continue;
      }
      const bill: ParsedBill | null = await AutoBook.parse(text);
      if (bill === null) {
        list.push({
          key: s.key, seq: seq, status: 'fail', dc: '', amountText: '', label: '认不出是账单', text: text
        });
        continue;
      }
      const row: ShotRow = {
        key: s.key,
        seq: seq,
        status: 'pending',
        dc: bill.direction,
        amountText: this.money(bill.amountCents),
        label: bill.peer !== '' ? bill.peer : (bill.hints !== '' ? bill.hints : '已认出金额'),
        text: text
      };
      if (this.isHighConf(text, bill)) {
        const ok = await DBManager.addAutoTxn(bill.direction, bill.amountCents,
          bill.categoryId, bill.accountId, bill.peer, '', bill.occurredAt, '极速记账');
        await DBManager.markShotUsed(s.key, ok ? 1 : 0);
        row.status = ok ? 'done' : 'dup';
        row.label = ok ? row.label : '同一笔两分钟内记过了';
        done++;
      } else {
        pending++;
      }
      list.push(row);
    }
    this.rows = list;
    this.doneCount = done;
    this.pendingCount = pending;
    if (pending === 0 && done === 0) {
      this.message = '这几张都没直接记上，底下看看哪张需要手动确认。';
    }
  }

  goConfirm(row: ShotRow): void {
    if (row.text === '') {
      this.getUIContext().getPromptAction().showToast({ message: '这张图没读出字，直接重新截一张' });
      return;
    }
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AutoCapture',
      params: { text: row.text, mode: 'fast', shotKey: row.key }
    });
  }

  badgeOf(status: string): string {
    if (status === 'done') {
      return '已记';
    }
    if (status === 'dup') {
      return '已记过';
    }
    if (status === 'fail') {
      return '没认出';
    }
    return '待确认';
  }

  badgeColor(status: string): string {
    if (status === 'done') {
      return '#12A150';
    }
    if (status === 'dup') {
      return '#6B7280';
    }
    if (status === 'fail') {
      return '#E5484D';
    }
    return '#B45309';
  }

  @Builder
  rowItem(row: ShotRow) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(row.seq).fontSize(12).fontColor('#9CA3AF')
          Text(this.badgeOf(row.status))
            .fontSize(10)
            .fontColor(this.badgeColor(row.status))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor(row.status === 'done' ? '#EAF7EF'
              : (row.status === 'pending' ? '#FEF3C7' : '#F3F4F6'))
          if (row.amountText !== '') {
            Text(`${row.dc === Direction.IN ? '收入' : '支出'} ¥${row.amountText}`)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(row.dc === Direction.IN ? '#12A150' : '#1F2937')
          }
        }
        .width('100%')
        Text(row.label)
          .fontSize(11)
          .fontColor('#9CA3AF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (row.status === 'pending') {
        Text('确认 ›')
          .fontSize(13)
          .fontColor('#2563EB')
          .onClick(() => {
            this.goConfirm(row);
          })
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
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
        Text('极速记账')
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
          Column({ space: 8 }) {
            Row() {
              Text(this.working ? '正在认截图…' : (this.picking ? '正在打开相册…'
                : `认了 ${this.rows.length} 张 · 直接记 ${this.doneCount} 笔 · 待确认 ${this.pendingCount} 张`))
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#1F2937')
                .layoutWeight(1)
            }
            .width('100%')

            Text('一次最多框 9 张。方向、金额、账户、时间都对得上就直接记账，剩下的一笔一笔让你点确认。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')

            Button(this.rows.length === 0 ? '从相册框截图' : '再框几张')
              .type(ButtonType.Normal)
              .fontSize(14)
              .height(42)
              .width('100%')
              .fontColor(Color.White)
              .backgroundColor('#2563EB')
              .borderRadius(12)
              .margin({ top: 4 })
              .enabled(!this.working && !this.picking)
              .onClick(() => {
                this.openPicker();
              })
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          if (this.message !== '') {
            Text(this.message)
              .fontSize(12)
              .fontColor('#B45309')
              .width('100%')
              .padding(14)
              .borderRadius(12)
              .backgroundColor('#FFF7E6')
          }

          if (this.rows.length > 0) {
            Column({ space: 2 }) {
              ForEach(this.rows, (row: ShotRow) => {
                this.rowItem(row)
              }, (row: ShotRow) => `shot_${row.key}`)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 6, bottom: 6 })
            .borderRadius(16)
            .backgroundColor(Color.White)
          }

          Text('认过的截图会记下标记，同一张不会被认第二次。认错了去流水里改或删，那一笔不会被重新记一遍。')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .width('100%')
            .padding({ left: 4, right: 4, bottom: 8 })
        }
        .padding({ left: 14, right: 14, top: 4, bottom: 24 })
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
