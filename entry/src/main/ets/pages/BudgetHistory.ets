import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { DBManager, MonthBudgetStat, CategoryBudget } from '../data/DBManager';

/**
 * 预算历史：近 12 个自然月的额度与实花。
 * - 上方：柱状图（柱=当月已花，横杠=当月额度，折线串联趋势）
 * - 下方：按月列表，点开看当月各分类明细
 */
@Entry
@Component
struct BudgetHistoryPage {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State stats: MonthBudgetStat[] = [];
  @State chartH: number = 190;
  @State topInset: number = 0;
  @State spanMonths: number = 12;
  @State expanded: string = '';
  @State breakdown: CategoryBudget[] = [];
  @State loading: boolean = true;
  private ready: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  aboutToAppear(): void {
    this.measureSafeArea();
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
    this.stats = await DBManager.budgetHistory(this.spanMonths);
    this.loading = false;
    if (this.ready) {
      this.drawChart();
    }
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
    if (cents >= 1000000) {
      return `¥${(cents / 100000).toFixed(1)}k`;
    }
    return `¥${Math.round(cents / 100)}`;
  }

  monthLabel(period: string): string {
    const mm = period.substring(5, 7);
    return `${Number.parseInt(mm)} 月`;
  }

  barColor(spent: number, limit: number): string {
    if (limit > 0 && spent > limit) {
      return 'rgba(229,72,77,0.9)';
    }
    if (limit > 0 && spent / limit >= 0.8) {
      return 'rgba(229,161,0,0.9)';
    }
    if (limit === 0) {
      return 'rgba(156,163,175,0.75)';
    }
    return 'rgba(37,99,235,0.85)';
  }

  /** 近 12 月合计、月均、超支月数、最高月 */
  totalCents(): number {
    let s = 0;
    for (let i = 0; i < this.stats.length; i++) {
      s += this.stats[i].spentCents;
    }
    return s;
  }

  avgCents(): number {
    if (this.stats.length === 0) {
      return 0;
    }
    return Math.round(this.totalCents() / this.stats.length);
  }

  overCount(): number {
    let n = 0;
    for (let i = 0; i < this.stats.length; i++) {
      const s = this.stats[i];
      if (s.limitCents > 0 && s.spentCents > s.limitCents) {
        n++;
      }
    }
    return n;
  }

  peakPeriod(): string {
    let max = -1;
    let period = '';
    for (let i = 0; i < this.stats.length; i++) {
      if (this.stats[i].spentCents > max) {
        max = this.stats[i].spentCents;
        period = this.stats[i].period;
      }
    }
    return period;
  }

  drawChart(): void {
    const c = this.ctx;
    const w: number = c.width;
    const h: number = c.height;
    c.clearRect(0, 0, w, h);
    const n = this.stats.length;
    if (n === 0 || w <= 0 || h <= 0) {
      return;
    }
    let maxV = 10000;
    for (let i = 0; i < n; i++) {
      const s = this.stats[i];
      if (s.spentCents > maxV) {
        maxV = s.spentCents;
      }
      if (s.limitCents > maxV) {
        maxV = s.limitCents;
      }
    }
    maxV = maxV * 1.14;
    const padTop = 12;
    const padBottom = 20;
    const padLeft = 4;
    const padRight = 4;
    const plotW = w - padLeft - padRight;
    const plotH = h - padTop - padBottom;
    const step = plotW / n;
    const barW = Math.min(step * 0.55, 18);
    const base = padTop + plotH;
    const yOf = (v: number): number => padTop + (1 - v / maxV) * plotH;

    c.strokeStyle = '#F2F3F5';
    c.lineWidth = 1;
    for (let g = 0; g <= 1; g++) {
      const y = padTop + plotH * g;
      c.beginPath();
      c.moveTo(padLeft, y);
      c.lineTo(padLeft + plotW, y);
      c.stroke();
    }

    for (let i = 0; i < n; i++) {
      const s = this.stats[i];
      const cx = padLeft + step * (i + 0.5);
      const top = yOf(s.spentCents);
      if (base - top > 0.5) {
        c.fillStyle = this.barColor(s.spentCents, s.limitCents);
        c.fillRect(cx - barW / 2, top, barW, base - top);
      }
      if (s.limitCents > 0) {
        const yl = yOf(s.limitCents);
        c.strokeStyle = '#8C8C8C';
        c.lineWidth = 1.5;
        c.beginPath();
        c.moveTo(cx - barW / 2 - 2, yl);
        c.lineTo(cx + barW / 2 + 2, yl);
        c.stroke();
      }
      if (i % 2 === 0 || i === n - 1) {
        c.fillStyle = '#9CA3AF';
        c.font = '9vp sans-serif';
        c.textAlign = 'center';
        c.fillText(this.monthLabel(s.period), cx, h - 4);
      }
    }

    // 折线：串起各月柱顶
    c.strokeStyle = 'rgba(31,41,55,0.75)';
    c.lineWidth = 1.5;
    c.beginPath();
    for (let i = 0; i < n; i++) {
      const s = this.stats[i];
      const cx = padLeft + step * (i + 0.5);
      const cy = yOf(s.spentCents);
      if (i === 0) {
        c.moveTo(cx, cy);
      } else {
        c.lineTo(cx, cy);
      }
    }
    c.stroke();
  }

  async toggle(period: string): Promise<void> {
    if (this.expanded === period) {
      this.expanded = '';
      this.breakdown = [];
      return;
    }
    this.expanded = period;
    this.breakdown = [];
    this.breakdown = await DBManager.monthBreakdown(period);
  }

  @Builder
  trendCard() {
    Column({ space: 6 }) {
      Canvas(this.ctx)
        .width('100%')
        .height(this.chartH)
        .onReady(() => {
          this.ready = true;
          this.drawChart();
        })
      Row({ space: 14 }) {
        Row({ space: 4 }) {
          Row().width(8).height(8).borderRadius(2).backgroundColor('#2563EB')
          Text('当月已花').fontSize(10).fontColor('#9CA3AF')
        }
        Row({ space: 4 }) {
          Row().width(10).height(2).backgroundColor('#8C8C8C')
          Text('当月额度').fontSize(10).fontColor('#9CA3AF')
        }
        Text('灰柱=没设额度').fontSize(10).fontColor('#9CA3AF').layoutWeight(1).textAlign(TextAlign.End)
      }
      .width('100%')
      .padding({ top: 4 })
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 12, bottom: 10 })
    .borderRadius(16)
    .backgroundColor(Color.White)
  }

  @Builder
  monthRow(s: MonthBudgetStat) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(this.monthLabel(s.period)).fontSize(15).fontColor('#1F2937')
          Text(s.limitCents > 0 ? `额度 ${this.money(s.limitCents)}` : '未设额度')
            .fontSize(11)
            .fontColor(s.limitCents > 0 ? '#9CA3AF' : '#B0B5BD')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 2 }) {
          Text(this.money(s.spentCents))
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(s.limitCents > 0 && s.spentCents > s.limitCents ? '#E5484D' : '#1F2937')
          if (s.limitCents > 0) {
            Text(s.spentCents > s.limitCents ?
              `超 ${this.money(s.spentCents - s.limitCents)}` :
              `剩 ${this.money(s.limitCents - s.spentCents)}`)
              .fontSize(11)
              .fontColor(s.spentCents > s.limitCents ? '#E5484D' : '#9CA3AF')
          } else {
            Text('未设额度').fontSize(11).fontColor('#B0B5BD')
          }
        }
        .alignItems(HorizontalAlign.End)

        Text(this.expanded === s.period ? '⌃' : '⌄')
          .fontSize(13)
          .fontColor('#B0B5BD')
      }
      .width('100%')

      if (this.expanded === s.period) {
        if (this.breakdown.length === 0) {
          Text('这个月没有可展开的分类记录。').fontSize(11).fontColor('#9CA3AF').width('100%')
        } else {
          Column({ space: 8 }) {
            ForEach(this.breakdown, (b: CategoryBudget) => {
              Column({ space: 4 }) {
                Row({ space: 8 }) {
                  Text(b.name).fontSize(12).fontColor('#4B5563').layoutWeight(1)
                  Text(b.limitCents > 0 ? `${this.money(b.spentCents)} / ${this.money(b.limitCents)}` :
                    `已花 ${this.money(b.spentCents)}`)
                    .fontSize(11)
                    .fontColor(b.limitCents > 0 && b.spentCents > b.limitCents ? '#E5484D' : '#6B7280')
                }
                .width('100%')
                if (b.limitCents > 0) {
                  Stack({ alignContent: Alignment.Start }) {
                    Row().width('100%').height(3).borderRadius(2).backgroundColor('#E7E9EC')
                    Row()
                      .width(`${Math.min(b.spentCents / b.limitCents * 100, 100).toFixed(1)}%`)
                      .height(3)
                      .borderRadius(2)
                      .backgroundColor(b.spentCents > b.limitCents ? '#E5484D' : '#2563EB')
                  }
                  .width('100%')
                  .height(3)
                }
              }
              .width('100%')
            }, (b: CategoryBudget) => `${s.period}-${b.categoryId}`)
          }
          .width('100%')
          .padding(10)
          .borderRadius(10)
          .backgroundColor('#F7F8FA')
        }
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .onClick(() => {
      this.toggle(s.period);
    })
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
        Text('预算历史')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Button('分析 ›')
          .type(ButtonType.Normal)
          .fontSize(13)
          .fontColor('#2563EB')
          .backgroundColor('#EEF2FF')
          .borderRadius(14)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Analysis' });
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 + this.topInset, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          if (this.loading) {
            Text('正在统计…').fontSize(13).fontColor('#9CA3AF').padding(30)
          } else if (this.stats.length === 0) {
            Text('还没有可统计的月份。').fontSize(13).fontColor('#9CA3AF').padding(30)
          } else {
            Column({ space: 10 }) {
              Row({ space: 6 }) {
                Text(this.money(this.totalCents())).fontSize(22).fontWeight(FontWeight.Bold).fontColor('#1F2937')
                Text(`近 ${this.spanMonths} 月共花`).fontSize(11).fontColor('#9CA3AF').layoutWeight(1)
              }
              .width('100%')
              Row({ space: 8 }) {
                Text(`月均 ${this.money(this.avgCents())}`).fontSize(12).fontColor('#6B7280').layoutWeight(1)
                Text(this.overCount() > 0 ? `超支 ${this.overCount()} 个月` : '每个月都没超')
                  .fontSize(12)
                  .fontColor(this.overCount() > 0 ? '#E5484D' : '#12A150')
              }
              .width('100%')
              Text(this.peakPeriod() === '' ? '' : `花得最多的是 ${this.peakPeriod().replace('-', ' 年 ')} 月`)
                .fontSize(11)
                .fontColor('#9CA3AF')
                .width('100%')
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor(Color.White)

            this.trendCard()

            Column({ space: 0 }) {
              Text('逐月明细')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor('#1F2937')
                .width('100%')
                .padding({ bottom: 2 })
              Text('点一行看当月各分类的额度和实花。')
                .fontSize(11)
                .fontColor('#9CA3AF')
                .width('100%')
                .padding({ bottom: 4 })
              ForEach(this.stats, (s: MonthBudgetStat) => {
                Column() {
                  this.monthRow(s)
                  Divider().color('#F0F1F3')
                }
                .width('100%')
              }, (s: MonthBudgetStat) => `${s.period}-${s.limitCents}-${s.spentCents}-${this.expanded}`)
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor(Color.White)

            Text('口径：按自然月统计支出，转过他人的钱也算支出，收入不进预算。额度取当月生效的额度（没有当月快照时用长期沿用的额度）。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding(14)
              .borderRadius(12)
              .backgroundColor(Color.White)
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
    .backgroundColor('#F5F6F8')
  }
}
