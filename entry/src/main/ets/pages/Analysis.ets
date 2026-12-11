import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { DBManager, BudgetOverview, MonthSummary } from '../data/DBManager';

/** 环形图的一瓣：某分类当月支出 */
interface SliceItem {
  id: number;
  name: string;
  cents: number;
  lastCents: number;
  color: string;
}

/** 环比变化项 */
interface DeltaItem {
  name: string;
  delta: number;
  color: string;
}

const PALETTE: string[] = [
  '#2563EB', '#12A150', '#E5A100', '#7C3AED', '#E5484D',
  '#0EA5E9', '#F97316', '#14B8A6', '#A855F7', '#6B7280'
];

/**
 * 收支分析：一个月的钱花在哪、和上个月比多了少了。
 * - 环形图：各分类占当月支出的比例
 * - 列表：金额、占比、环比方向
 * - 变化：比上月多花/少花最多的几类
 */
@Entry
@Component
struct AnalysisPage {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State period: string = '';
  @State slices: SliceItem[] = [];
  @State deltas: DeltaItem[] = [];
  @State total: number = 0;
  @State lastTotal: number = 0;
  @State income: number = 0;
  @State loading: boolean = true;
  @State topInset: number = 0;
  @State chartH: number = 200;
  private ready: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  aboutToAppear(): void {
    this.period = AnalysisPage.currentPeriod();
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

  static currentPeriod(): string {
    const d = new Date();
    const mm = (d.getMonth() + 1).toString().padStart(2, '0');
    return `${d.getFullYear()}-${mm}`;
  }

  /** period 加减一个月 */
  shift(period: string, delta: number): string {
    const y = Number.parseInt(period.substring(0, 4));
    const m = Number.parseInt(period.substring(5, 7));
    const d = new Date(y, m - 1 + delta, 1);
    const mm = (d.getMonth() + 1).toString().padStart(2, '0');
    return `${d.getFullYear()}-${mm}`;
  }

  monthLabel(period: string): string {
    if (period === '') {
      return '';
    }
    return `${period.substring(0, 4)} 年 ${Number.parseInt(period.substring(5, 7))} 月`;
  }

  canNext(): boolean {
    return this.shift(this.period, 1) <= AnalysisPage.currentPeriod();
  }

  async load(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    this.loading = true;
    const last = this.shift(this.period, -1);
    const ov: BudgetOverview = await DBManager.budgetOverview(this.period, last);
    const sum: MonthSummary = await DBManager.monthSummary(this.period);
    const lastSum: MonthSummary = await DBManager.monthSummary(last);

    const out: SliceItem[] = [];
    const deltaOut: DeltaItem[] = [];
    for (let i = 0; i < ov.items.length; i++) {
      const it = ov.items[i];
      if (it.spentCents <= 0) {
        continue;
      }
      out.push({
        id: it.categoryId,
        name: it.name,
        cents: it.spentCents,
        lastCents: it.lastSpentCents,
        color: this.colorOf(it.categoryId)
      });
      if (it.spentCents !== it.lastSpentCents) {
        deltaOut.push({
          name: it.name,
          delta: it.spentCents - it.lastSpentCents,
          color: this.colorOf(it.categoryId)
        });
      }
    }
    if (ov.uncategorizedCents > 0) {
      out.push({
        id: 0,
        name: '未归类',
        cents: ov.uncategorizedCents,
        lastCents: 0,
        color: '#9CA3AF'
      });
    }
    out.sort((a: SliceItem, b: SliceItem): number => b.cents - a.cents);
    deltaOut.sort((a: DeltaItem, b: DeltaItem): number => Math.abs(b.delta) - Math.abs(a.delta));

    this.slices = out;
    this.deltas = deltaOut.slice(0, 6);
    this.total = ov.totalSpentCents;
    this.lastTotal = lastSum.expenseCents;
    this.income = sum.incomeCents;
    this.loading = false;
    if (this.ready) {
      this.drawRing();
    }
  }

  /** 同一分类跨月保持同色 */
  colorOf(id: number): string {
    if (id <= 0) {
      return '#9CA3AF';
    }
    return PALETTE[id % PALETTE.length];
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

  ratio(cents: number): string {
    if (this.total <= 0) {
      return '0%';
    }
    const p = cents / this.total * 100;
    return p >= 10 ? `${p.toFixed(0)}%` : `${p.toFixed(1)}%`;
  }

  diffCents(): number {
    return this.total - this.lastTotal;
  }

  diffText(): string {
    const d = this.diffCents();
    if (this.lastTotal <= 0) {
      return this.total > 0 ? '上月没有支出记录' : '';
    }
    const p = Math.abs(d) / this.lastTotal * 100;
    if (Math.abs(d) < 100) {
      return '和上月差不多';
    }
    return d > 0 ? `比上月多花 ${this.money(d)}（+${p.toFixed(0)}%）` :
      `比上月少花 ${this.money(-d)}（-${p.toFixed(0)}%）`;
  }

  drawRing(): void {
    const c = this.canvasCtx;
    const w: number = c.width;
    const h: number = c.height;
    c.clearRect(0, 0, w, h);
    if (w <= 0 || h <= 0) {
      return;
    }
    const cx = w / 2;
    const cy = h / 2;
    const r = Math.min(w, h) / 2 - 6;
    const ri = r * 0.62;

    if (this.total <= 0 || this.slices.length === 0) {
      c.beginPath();
      c.arc(cx, cy, r, 0, Math.PI * 2);
      c.arc(cx, cy, ri, Math.PI * 2, 0, true);
      c.closePath();
      c.fillStyle = '#F1F2F4';
      c.fill();
      c.fillStyle = '#9CA3AF';
      c.font = '12vp sans-serif';
      c.textAlign = 'center';
      c.fillText('这个月还没有支出', cx, cy + 4);
      return;
    }

    let start = -Math.PI / 2;
    for (let i = 0; i < this.slices.length; i++) {
      const s = this.slices[i];
      const sweep = s.cents / this.total * Math.PI * 2;
      c.beginPath();
      c.fillStyle = s.color;
      c.arc(cx, cy, r, start, start + sweep);
      c.arc(cx, cy, ri, start + sweep, start, true);
      c.closePath();
      c.fill();
      start += sweep;
    }

    c.fillStyle = '#1F2937';
    c.font = 'bold 19vp sans-serif';
    c.textAlign = 'center';
    c.fillText(this.money(this.total), cx, cy + 2);
    c.fillStyle = '#9CA3AF';
    c.font = '10vp sans-serif';
    c.fillText('本月支出', cx, cy + 20);
  }

  @Builder
  legendRow(s: SliceItem) {
    Row({ space: 8 }) {
      Row().width(8).height(8).borderRadius(4).backgroundColor(s.color)
      Text(s.name)
        .fontSize(13)
        .fontColor('#1F2937')
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.ratio(s.cents))
        .fontSize(12)
        .fontColor('#9CA3AF')
        .width(46)
        .textAlign(TextAlign.End)
      Text(this.money(s.cents))
        .fontSize(13)
        .fontColor('#1F2937')
        .width(86)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 7, bottom: 7 })
  }

  @Builder
  deltaRow(d: DeltaItem) {
    Row({ space: 8 }) {
      Row().width(8).height(8).borderRadius(4).backgroundColor(d.color)
      Text(d.name)
        .fontSize(13)
        .fontColor('#1F2937')
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(d.delta > 0 ? `↑ ${this.money(d.delta)}` : `↓ ${this.money(-d.delta)}`)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(d.delta > 0 ? '#E5484D' : '#12A150')
    }
    .width('100%')
    .padding({ top: 7, bottom: 7 })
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
        Text('收支分析')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('    ').fontSize(15)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 + this.topInset, bottom: 4 })

      Scroll() {
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            Text('上月')
              .fontSize(12)
              .fontColor('#4B5563')
              .width(52)
              .height(30)
              .borderRadius(8)
              .backgroundColor('#EDEEF0')
              .textAlign(TextAlign.Center)
              .onClick(() => {
                this.period = this.shift(this.period, -1);
                this.load();
              })
            Text(this.monthLabel(this.period))
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
            Text('下月')
              .fontSize(12)
              .fontColor(this.canNext() ? '#4B5563' : '#C7CBD1')
              .width(52)
              .height(30)
              .borderRadius(8)
              .backgroundColor(this.canNext() ? '#EDEEF0' : '#F5F6F8')
              .textAlign(TextAlign.Center)
              .onClick(() => {
                if (this.canNext()) {
                  this.period = this.shift(this.period, 1);
                  this.load();
                }
              })
          }
          .width('100%')

          if (this.loading) {
            Text('正在统计…').fontSize(13).fontColor('#9CA3AF').padding(30)
          } else {
            Column({ space: 6 }) {
              Row({ space: 6 }) {
                Text(this.money(this.total))
                  .fontSize(24)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#1F2937')
                Text('本月支出')
                  .fontSize(11)
                  .fontColor('#9CA3AF')
                  .layoutWeight(1)
              }
              .width('100%')
              Text(this.diffText())
                .fontSize(12)
                .fontColor(this.diffCents() > 0 ? '#E5484D' : (this.diffCents() < 0 ? '#12A150' : '#9CA3AF'))
                .width('100%')
              Row({ space: 8 }) {
                Text(`收入 ${this.money(this.income)}`).fontSize(12).fontColor('#12A150').layoutWeight(1)
                Text(`结余 ${this.money(this.income - this.total)}`).fontSize(12).fontColor('#6B7280')
              }
              .width('100%')
              .padding({ top: 2 })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding(16)
            .borderRadius(16)
            .backgroundColor(Color.White)

            Column({ space: 4 }) {
              Canvas(this.canvasCtx)
                .width('100%')
                .height(this.chartH)
                .onReady(() => {
                  this.ready = true;
                  this.drawRing();
                })
              Column() {
                ForEach(this.slices, (s: SliceItem) => {
                  Column() {
                    this.legendRow(s)
                    Divider().color('#F3F4F6')
                  }
                  .width('100%')
                }, (s: SliceItem) => `${this.period}-${s.id}-${s.cents}`)
              }
              .width('100%')
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(16)
            .backgroundColor(Color.White)

            if (this.deltas.length > 0 && this.lastTotal > 0) {
              Column({ space: 2 }) {
                Text('和上月比，变了多少')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#1F2937')
                  .width('100%')
                  .padding({ bottom: 2 })
                Text('红色是多花的，绿色是省下的。')
                  .fontSize(11)
                  .fontColor('#9CA3AF')
                  .width('100%')
                  .padding({ bottom: 4 })
                Column() {
                  ForEach(this.deltas, (d: DeltaItem) => {
                    Column() {
                      this.deltaRow(d)
                      Divider().color('#F3F4F6')
                    }
                    .width('100%')
                  }, (d: DeltaItem) => `${this.period}-${d.name}-${d.delta}`)
                }
                .width('100%')
              }
              .width('100%')
              .alignItems(HorizontalAlign.Start)
              .padding(16)
              .borderRadius(16)
              .backgroundColor(Color.White)
            }

            Text('口径：按自然月统计支出，转账本金不计入，手续费和未归类的支出都算。占比按当月总支出算。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding(14)
              .borderRadius(12)
              .backgroundColor(Color.White)
          }
        }
        .padding({ left: 14, right: 14, top: 6, bottom: 24 })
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
