import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { DBManager, NetPoint, NetSeries } from '../data/DBManager';

/**
 * 净资产曲线
 * - 顶部：当前净资产 + 区间涨跌
 * - 主体：折线图（Canvas 手绘），带面积填充
 * - 底部：区间最高/最低/首尾、期间收支合计、数据来源说明
 */
@Entry
@Component
struct NetWorth {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State points: NetPoint[] = [];
  @State incomeCents: number = 0;
  @State expenseCents: number = 0;
  @State maxCents: number = 0;
  @State minCents: number = 0;
  @State dayCount: number = 0;
  @State changeSum: number = 0;
  @State days: number = 30;
  @State loading: boolean = true;
  @State topInset: number = 0;
  @State chartW: number = 0;
  @State chartH: number = 220;
  private ready: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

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
    this.loading = true;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    await DBManager.writeDailySnapshot();
    const s: NetSeries = await DBManager.netSeries(this.days);
    this.points = s.points;
    this.incomeCents = s.incomeCents;
    this.expenseCents = s.expenseCents;
    this.recalcStats();
    this.loading = false;
    if (this.ready) {
      this.drawChart();
    }
  }

  /** 把区间的最高/最低/天数/涨跌先算成状态值，避免首帧显示占位符 */
  recalcStats(): void {
    const n = this.points.length;
    // 点数 = 区间天数 + 1（首点是区间开始前的收盘值），展示天数按区间天数算
    this.dayCount = this.days > 0 ? this.days : (n > 1 ? n - 1 : 0);
    if (n === 0) {
      this.dayCount = 0;
      this.maxCents = 0;
      this.minCents = 0;
      this.changeSum = 0;
      return;
    }
    let max = this.points[0].netCents;
    let min = this.points[0].netCents;
    for (let i = 1; i < n; i++) {
      const v = this.points[i].netCents;
      if (v > max) {
        max = v;
      }
      if (v < min) {
        min = v;
      }
    }
    this.maxCents = max;
    this.minCents = min;
    this.changeSum = this.points[n - 1].netCents - this.points[0].netCents;
  }

  money(cents: number): string {
    if (this.hideAmount) {
      return '***';
    }
    const sign = cents < 0 ? '-' : '';
    const abs = Math.abs(cents);
    const yuan = Math.floor(abs / 100);
    const fen = (abs % 100).toString().padStart(2, '0');
    return `${sign}¥${yuan}.${fen}`;
  }

  shortMoney(cents: number): string {
    const abs = Math.abs(cents);
    const sign = cents < 0 ? '-' : '';
    if (abs >= 1000000) {
      return `${sign}${(abs / 1000000).toFixed(2)}万`;
    }
    return `${sign}${(abs / 100).toFixed(0)}`;
  }

  cur(): number {
    return this.points.length > 0 ? this.points[this.points.length - 1].netCents : 0;
  }

  first(): number {
    return this.points.length > 0 ? this.points[0].netCents : 0;
  }

  changeCents(): number {
    return this.cur() - this.first();
  }

  maxPoint(): NetPoint | null {
    let best: NetPoint | null = null;
    for (let i = 0; i < this.points.length; i++) {
      if (best === null || this.points[i].netCents > best.netCents) {
        best = this.points[i];
      }
    }
    return best;
  }

  minPoint(): NetPoint | null {
    let best: NetPoint | null = null;
    for (let i = 0; i < this.points.length; i++) {
      if (best === null || this.points[i].netCents < best.netCents) {
        best = this.points[i];
      }
    }
    return best;
  }

  mmdd(date: string): string {
    if (date.length < 10) {
      return date;
    }
    return `${date.substring(5, 7)}/${date.substring(8, 10)}`;
  }

  drawChart(): void {
    const c = this.ctx;
    const w: number = c.width;
    const h: number = c.height;
    c.clearRect(0, 0, w, h);
    const n = this.points.length;
    if (n < 2 || w <= 0 || h <= 0) {
      return;
    }
    let min = this.points[0].netCents;
    let max = this.points[0].netCents;
    for (let i = 1; i < n; i++) {
      const v = this.points[i].netCents;
      if (v < min) {
        min = v;
      }
      if (v > max) {
        max = v;
      }
    }
    let span = max - min;
    if (span <= 0) {
      span = 10000;
      min -= 5000;
      max += 5000;
    }
    const padTop = 18;
    const padBottom = 22;
    const padLeft = 8;
    const padRight = 8;
    const plotW = w - padLeft - padRight;
    const plotH = h - padTop - padBottom;
    const yOf = (v: number): number => padTop + (max - v) / span * plotH;
    const xOf = (i: number): number => padLeft + plotW * i / (n - 1);

    // 三条横向参考线
    c.strokeStyle = '#F0F1F3';
    c.lineWidth = 1;
    for (let g = 0; g <= 2; g++) {
      const y = padTop + plotH * g / 2;
      c.beginPath();
      c.moveTo(padLeft, y);
      c.lineTo(padLeft + plotW, y);
      c.stroke();
    }

    // 面积
    const grad = c.createLinearGradient(0, padTop, 0, padTop + plotH);
    grad.addColorStop(0, 'rgba(37,99,235,0.18)');
    grad.addColorStop(1, 'rgba(37,99,235,0.02)');
    c.fillStyle = grad;
    c.beginPath();
    c.moveTo(xOf(0), yOf(this.points[0].netCents));
    for (let i = 1; i < n; i++) {
      c.lineTo(xOf(i), yOf(this.points[i].netCents));
    }
    c.lineTo(xOf(n - 1), padTop + plotH);
    c.lineTo(xOf(0), padTop + plotH);
    c.closePath();
    c.fill();

    // 折线
    const rising = this.points[n - 1].netCents >= this.points[0].netCents;
    c.strokeStyle = rising ? '#2563EB' : '#E5484D';
    c.lineWidth = 2;
    c.beginPath();
    c.moveTo(xOf(0), yOf(this.points[0].netCents));
    for (let i = 1; i < n; i++) {
      c.lineTo(xOf(i), yOf(this.points[i].netCents));
    }
    c.stroke();

    // 末点圆点
    c.fillStyle = rising ? '#2563EB' : '#E5484D';
    c.beginPath();
    c.arc(xOf(n - 1), yOf(this.points[n - 1].netCents), 3.5, 0, Math.PI * 2);
    c.fill();

    // 最高/最低文字
    c.fillStyle = '#9CA3AF';
    c.font = '10vp sans-serif';
    c.textAlign = 'right';
    c.fillText(`高 ${this.shortMoney(max)}`, w - padRight, yOf(max) - 4);
    c.fillText(`低 ${this.shortMoney(min)}`, w - padRight, yOf(min) + 12);
  }

  setDays(v: number): void {
    if (this.days !== v) {
      this.days = v;
      this.load();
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
        Text('净资产曲线')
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
          // 概览卡
          Column({ space: 8 }) {
            Row({ space: 8 }) {
              Text('当前净资产').fontSize(13).fontColor('#8C8C8C').layoutWeight(1)
              Text(this.points.length > 1 ? `${this.mmdd(this.points[1].date)} 起` : (this.points.length > 0 ? `${this.mmdd(this.points[0].date)} 起` : ''))
                .fontSize(11)
                .fontColor('#9CA3AF')
            }
            .width('100%')

            Text(this.money(this.cur()))
              .fontSize(30)
              .fontWeight(FontWeight.Bold)
              .fontColor('#1F2937')
              .width('100%')

            Row({ space: 6 }) {
              Text(this.changeSum >= 0 ? '↑' : '↓')
                .fontSize(13)
                .fontColor(this.changeSum >= 0 ? '#12A150' : '#E5484D')
              Text(`${this.money(Math.abs(this.changeSum))} · 区间${this.changeSum >= 0 ? '增长' : '下降'}`)
                .fontSize(13)
                .fontColor(this.changeSum >= 0 ? '#12A150' : '#E5484D')
              Blank()
            }
            .width('100%')

            Row({ space: 10 }) {
              Button('近 30 天')
                .fontSize(12)
                .height(32)
                .padding({ left: 4, right: 4 })
                .backgroundColor(this.days === 30 ? '#2563EB' : '#EDEEF0')
                .fontColor(this.days === 30 ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.setDays(30);
                })
              Button('近 90 天')
                .fontSize(12)
                .height(32)
                .padding({ left: 4, right: 4 })
                .backgroundColor(this.days === 90 ? '#2563EB' : '#EDEEF0')
                .fontColor(this.days === 90 ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.setDays(90);
                })
              Button('全部')
                .fontSize(12)
                .height(32)
                .padding({ left: 4, right: 4 })
                .backgroundColor(this.days === 0 ? '#2563EB' : '#EDEEF0')
                .fontColor(this.days === 0 ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.setDays(0);
                })
            }
            .width('100%')
            .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(18)
          .borderRadius(16)
          .backgroundColor(Color.White)

          // 曲线卡
          Column({ space: 8 }) {
            Text('曲线')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .width('100%')
            Canvas(this.ctx)
              .width('100%')
              .height(this.chartH)
              .onReady(() => {
                this.ready = true;
                this.drawChart();
              })
            Row() {
              Text(this.points.length > 0 ? this.mmdd(this.points[0].date) : '')
                .fontSize(10)
                .fontColor('#B0B5BD')
              Blank()
              Text(this.points.length > 0 ? this.mmdd(this.points[this.points.length - 1].date) : '')
                .fontSize(10)
                .fontColor('#B0B5BD')
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          // 区间数据
          Column({ space: 10 }) {
            Text('这段时间里')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .width('100%')
            Row() {
              Column({ space: 3 }) {
                Text('最高').fontSize(11).fontColor('#8C8C8C')
                Text(this.dayCount === 0 ? '-' : this.money(this.maxCents))
                  .fontSize(13).fontWeight(FontWeight.Medium).fontColor('#1F2937')
              }
              .alignItems(HorizontalAlign.Start)
              Blank()
              Column({ space: 3 }) {
                Text('最低').fontSize(11).fontColor('#8C8C8C')
                Text(this.dayCount === 0 ? '-' : this.money(this.minCents))
                  .fontSize(13).fontWeight(FontWeight.Medium).fontColor('#1F2937')
              }
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            Row() {
              Column({ space: 3 }) {
                Text('期间收入').fontSize(11).fontColor('#8C8C8C')
                Text(this.money(this.incomeCents)).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#12A150')
              }
              .alignItems(HorizontalAlign.Start)
              Blank()
              Column({ space: 3 }) {
                Text('期间支出').fontSize(11).fontColor('#8C8C8C')
                Text(this.money(this.expenseCents)).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#E5484D')
              }
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            Row() {
              Column({ space: 3 }) {
                Text('记了多少天').fontSize(11).fontColor('#8C8C8C')
                Text(`${this.dayCount} 天`).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#4B5563')
              }
              .alignItems(HorizontalAlign.Start)
              Blank()
              Column({ space: 3 }) {
                Text('区间涨跌').fontSize(11).fontColor('#8C8C8C')
                Text(this.money(this.changeSum))
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.changeSum >= 0 ? '#12A150' : '#E5484D')
              }
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          Text('说明：从装好 App 起，每次打开都会把当天的净资产写进本机快照；更早的点位是按账单流水倒推出来的，所以越早越粗略。曲线首点是区间开始前一天的收盘净值，底部收支统计的是区间内整天流水，所以「区间涨跌」= 期间收入 − 期间支出。')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .width('100%')
            .padding(14)
            .borderRadius(12)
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
