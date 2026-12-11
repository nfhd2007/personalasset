import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { DBManager, NetPoint, NetSeries } from '../data/DBManager';
import { AccountRow, AccTypeRow, TxnView } from '../data/Models';

/**
 * 资产总览页：一个页面看三件事——
 *  1) 总览：净资产 + 总资产/总负债，所有账户按金额从大到小排；
 *  2) 按类别：按账户类型分组（类型与颜色来自 account_type 表，自定义类型也自动成组），每组小计；
 *  3) 点进某个类别或某个账户：看这一组资产的净值曲线 + 流水。
 * 只统计「计入净值」的账户进汇总，没勾的照样列出来但标灰。
 */

interface AssetItem {
  id: number;
  name: string;
  type: string;
  typeName: string;
  typeColor: string;
  amountCents: number;   // 负债记成负数，方便小计与展示
  isLiability: boolean;
  includeInNet: boolean;
}

interface AssetGroup {
  type: string;
  typeName: string;
  color: string;
  count: number;
  totalCents: number;
  items: AssetItem[];
}

@Entry
@Component
struct AssetsPage {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State netCents: number = 0;
  @State assetsCents: number = 0;
  @State liabCents: number = 0;
  @State counted: number = 0;
  @State types: AccTypeRow[] = [];
  @State items: AssetItem[] = [];
  @State groups: AssetGroup[] = [];
  @State mode: string = 'overview';
  @State maxAbs: number = 0;
  @State topInset: number = 0;

  // ==== 二级视图：某一类 / 某个账户的曲线与流水 ====
  @State detailTitle: string = '';
  @State detailColor: string = '#2563EB';
  @State detailCents: number = 0;
  @State dPoints: NetPoint[] = [];
  @State dDays: number = 30;
  @State dIncome: number = 0;
  @State dExpense: number = 0;
  @State dTxns: TxnView[] = [];
  @State dOffset: number = 0;
  @State dHasMore: boolean = false;
  @State dTotal: number = 0;
  @State dLoading: boolean = true;
  @State chartH: number = 190;
  private detailIds: number[] = [];
  private chartReady: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private cctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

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
    const accs: AccountRow[] = await DBManager.listAccounts();
    this.types = await DBManager.listAccountTypes();

    let assets = 0;
    let liab = 0;
    let counted = 0;
    let maxAbs = 0;
    const items: AssetItem[] = [];
    for (let i = 0; i < accs.length; i++) {
      const a = accs[i];
      const isL = a.isLiability === 1;
      // 资产 = 余额 + 市值；负债只按余额扣
      const val = isL ? a.balanceCents : a.balanceCents + a.marketValueCents;
      const inc = a.includeInNet === 1;
      if (inc) {
        counted++;
        if (isL) {
          liab += val;
        } else {
          assets += val;
        }
      }
      const signed = isL ? -val : val;
      const abs = Math.abs(signed);
      if (inc && abs > maxAbs) {
        maxAbs = abs;
      }
      items.push({
        id: a.id,
        name: a.name,
        type: a.type,
        typeName: this.typeNameOf(a.type),
        typeColor: this.typeColorOf(a.type),
        amountCents: signed,
        isLiability: isL,
        includeInNet: inc
      });
    }
    items.sort((x: AssetItem, y: AssetItem) => Math.abs(y.amountCents) - Math.abs(x.amountCents));

    this.assetsCents = assets;
    this.liabCents = liab;
    this.netCents = assets - liab;
    this.counted = counted;
    this.items = items;
    this.maxAbs = maxAbs;
    this.groups = this.buildGroups(items);
  }

  /** 分组顺序跟类型表一致：资产类在前、负债类在后，自定义类型按它自己的 sort_order 落位 */
  buildGroups(items: AssetItem[]): AssetGroup[] {
    const out: AssetGroup[] = [];
    for (let i = 0; i < this.types.length; i++) {
      const t = this.types[i];
      const g: AssetGroup = {
        type: t.code, typeName: t.name, color: t.color,
        count: 0, totalCents: 0, items: []
      };
      for (let j = 0; j < items.length; j++) {
        if (items[j].type === t.code) {
          g.items.push(items[j]);
          g.totalCents += items[j].amountCents;
          g.count++;
        }
      }
      if (g.count > 0) {
        out.push(g);
      }
    }
    // 兜底：类型表里找不到的旧 code（类型被删过），单独成一组，别让账户凭空消失
    const known: string[] = [];
    for (let i = 0; i < this.types.length; i++) {
      known.push(this.types[i].code);
    }
    for (let j = 0; j < items.length; j++) {
      const ty: string = items[j].type;
      if (known.includes(ty)) {
        continue;
      }
      let idx: number = -1;
      for (let k = 0; k < out.length; k++) {
        if (out[k].type === ty) {
          idx = k;
          break;
        }
      }
      if (idx < 0) {
        out.push({ type: ty, typeName: items[j].typeName, color: '#8C8C8C', count: 0, totalCents: 0, items: [] });
        idx = out.length - 1;
      }
      out[idx].items.push(items[j]);
      out[idx].totalCents += items[j].amountCents;
      out[idx].count++;
    }
    return out;
  }

  /** 类型名：先查类型表，查不到用 code 兜底（防止类型被删后账户还挂着旧 code） */
  typeNameOf(type: string): string {
    for (let i = 0; i < this.types.length; i++) {
      if (this.types[i].code === type) {
        return this.types[i].name;
      }
    }
    return type === '' ? '其他' : type;
  }

  typeColorOf(type: string): string {
    for (let i = 0; i < this.types.length; i++) {
      if (this.types[i].code === type) {
        return this.types[i].color;
      }
    }
    return '#8C8C8C';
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

  /** 条子长度：按全页最大账户归一，短账户也能看出量级；0 元不画条 */
  barWidth(cents: number): string {
    if (this.maxAbs <= 0 || cents === 0) {
      return '0%';
    }
    const v = Math.abs(cents) / this.maxAbs * 100;
    return `${Math.max(v, 2)}%`;
  }

  // ==== 二级视图：曲线 + 流水 ====

  openDetail(title: string, color: string, cents: number, ids: number[]): void {
    this.detailTitle = title;
    this.detailColor = color;
    this.detailCents = cents;
    this.detailIds = ids;
    this.dDays = 30;
    this.dTxns = [];
    this.dOffset = 0;
    this.dHasMore = false;
    this.dTotal = 0;
    this.loadDetail();
  }

  closeDetail(): void {
    this.detailTitle = '';
    this.detailIds = [];
    this.dTxns = [];
    this.dPoints = [];
  }

  /** 单账户详情说「这个账户」，整组详情说「这一组」 */
  scopeWord(): string {
    return this.detailIds.length === 1 ? '这个账户' : '这一组';
  }

  async loadDetail(): Promise<void> {
    this.dLoading = true;
    try {
      const s: NetSeries = await DBManager.groupSeries(this.detailIds, this.dDays);
      this.dPoints = s.points;
      this.dIncome = s.incomeCents;
      this.dExpense = s.expenseCents;
      const first = await DBManager.accountTxns(this.detailIds, 0, 30);
      this.dTxns = first.items;
      this.dOffset = first.items.length;
      this.dHasMore = first.hasMore;
      this.dTotal = first.totalCount;
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: `读取失败：${(err as Error).message}` });
    }
    this.dLoading = false;
    if (this.chartReady) {
      this.drawChart();
    }
  }

  async loadMoreTxns(): Promise<void> {
    const page = await DBManager.accountTxns(this.detailIds, this.dOffset, 30);
    this.dTxns = this.dTxns.concat(page.items);
    this.dOffset += page.items.length;
    this.dHasMore = page.hasMore;
  }

  setDetailDays(v: number): void {
    if (this.dDays !== v) {
      this.dDays = v;
      this.loadDetail();
    }
  }

  dCur(): number {
    return this.dPoints.length > 0 ? this.dPoints[this.dPoints.length - 1].netCents : 0;
  }

  dChange(): number {
    if (this.dPoints.length < 2) {
      return 0;
    }
    return this.dPoints[this.dPoints.length - 1].netCents - this.dPoints[0].netCents;
  }

  dStartDate(): string {
    if (this.dPoints.length > 1) {
      return this.mmdd(this.dPoints[1].date);
    }
    if (this.dPoints.length > 0) {
      return this.mmdd(this.dPoints[0].date);
    }
    return '';
  }

  mmdd(date: string): string {
    if (date.length < 10) {
      return date;
    }
    return `${date.substring(5, 7)}/${date.substring(8, 10)}`;
  }

  shortMoney(cents: number): string {
    const abs = Math.abs(cents);
    const sign = cents < 0 ? '-' : '';
    if (abs >= 1000000) {
      return `${sign}${(abs / 1000000).toFixed(2)}万`;
    }
    return `${sign}${(abs / 100).toFixed(0)}`;
  }

  drawChart(): void {
    const c = this.cctx;
    const w: number = c.width;
    const h: number = c.height;
    c.clearRect(0, 0, w, h);
    const n = this.dPoints.length;
    if (n < 2 || w <= 0 || h <= 0) {
      return;
    }
    let min = this.dPoints[0].netCents;
    let max = this.dPoints[0].netCents;
    for (let i = 1; i < n; i++) {
      const v = this.dPoints[i].netCents;
      if (v < min) {
        min = v;
      }
      if (v > max) {
        max = v;
      }
    }
    let span = max - min;
    const flat = max === min;
    if (span <= 0) {
      span = 10000;
      min -= 5000;
      max += 5000;
    }
    const padTop = 14;
    const padBottom = 20;
    const padLeft = 6;
    const padRight = 6;
    const plotW = w - padLeft - padRight;
    const plotH = h - padTop - padBottom;
    const yOf = (v: number): number => padTop + (max - v) / span * plotH;
    const xOf = (i: number): number => padLeft + plotW * i / (n - 1);

    c.strokeStyle = '#F0F1F3';
    c.lineWidth = 1;
    for (let g = 0; g <= 2; g++) {
      const y = padTop + plotH * g / 2;
      c.beginPath();
      c.moveTo(padLeft, y);
      c.lineTo(padLeft + plotW, y);
      c.stroke();
    }

    const grad = c.createLinearGradient(0, padTop, 0, padTop + plotH);
    grad.addColorStop(0, 'rgba(37,99,235,0.16)');
    grad.addColorStop(1, 'rgba(37,99,235,0.02)');
    c.fillStyle = grad;
    c.beginPath();
    c.moveTo(xOf(0), yOf(this.dPoints[0].netCents));
    for (let i = 1; i < n; i++) {
      c.lineTo(xOf(i), yOf(this.dPoints[i].netCents));
    }
    c.lineTo(xOf(n - 1), padTop + plotH);
    c.lineTo(xOf(0), padTop + plotH);
    c.closePath();
    c.fill();

    const rising = this.dPoints[n - 1].netCents >= this.dPoints[0].netCents;
    c.strokeStyle = rising ? this.detailColor : '#E5484D';
    c.lineWidth = 2;
    c.beginPath();
    c.moveTo(xOf(0), yOf(this.dPoints[0].netCents));
    for (let i = 1; i < n; i++) {
      c.lineTo(xOf(i), yOf(this.dPoints[i].netCents));
    }
    c.stroke();

    c.fillStyle = rising ? this.detailColor : '#E5484D';
    c.beginPath();
    c.arc(xOf(n - 1), yOf(this.dPoints[n - 1].netCents), 3.5, 0, Math.PI * 2);
    c.fill();

    c.fillStyle = '#9CA3AF';
    c.font = '10vp sans-serif';
    c.textAlign = 'right';
    if (flat) {
      // 整段都是同一个数值（比如还没钱的账户）：只标一次，不编造「高/低」
      c.fillText(this.money(this.dPoints[n - 1].netCents), w - padRight, yOf(this.dPoints[n - 1].netCents) - 6);
    } else {
      c.fillText(`高 ${this.shortMoney(max)}`, w - padRight, yOf(max) - 4);
      c.fillText(`低 ${this.shortMoney(min)}`, w - padRight, yOf(min) + 12);
    }
  }

  @Builder
  detailView() {
    Column({ space: 12 }) {
      // 概览
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text(this.detailTitle).fontSize(13).fontColor('#8C8C8C').layoutWeight(1)
          Text(this.dStartDate() === '' ? '' : `${this.dStartDate()} 起`)
            .fontSize(11)
            .fontColor('#9CA3AF')
        }
        .width('100%')

        Text(this.money(this.dCur()))
          .fontSize(30)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1F2937')
          .width('100%')

        Row({ space: 6 }) {
          Text(this.dChange() >= 0 ? '↑' : '↓')
            .fontSize(13)
            .fontColor(this.dChange() >= 0 ? '#12A150' : '#E5484D')
          Text(`${this.money(Math.abs(this.dChange()))} · 区间${this.dChange() >= 0 ? '增长' : '下降'}`)
            .fontSize(13)
            .fontColor(this.dChange() >= 0 ? '#12A150' : '#E5484D')
          Blank()
        }
        .width('100%')

        Row({ space: 10 }) {
          Button('近 30 天')
            .fontSize(12)
            .height(30)
            .padding({ left: 4, right: 4 })
            .backgroundColor(this.dDays === 30 ? '#2563EB' : '#EDEEF0')
            .fontColor(this.dDays === 30 ? '#FFFFFF' : '#4B5563')
            .onClick(() => {
              this.setDetailDays(30);
            })
          Button('近 90 天')
            .fontSize(12)
            .height(30)
            .padding({ left: 4, right: 4 })
            .backgroundColor(this.dDays === 90 ? '#2563EB' : '#EDEEF0')
            .fontColor(this.dDays === 90 ? '#FFFFFF' : '#4B5563')
            .onClick(() => {
              this.setDetailDays(90);
            })
          Button('全部')
            .fontSize(12)
            .height(30)
            .padding({ left: 4, right: 4 })
            .backgroundColor(this.dDays === 0 ? '#2563EB' : '#EDEEF0')
            .fontColor(this.dDays === 0 ? '#FFFFFF' : '#4B5563')
            .onClick(() => {
              this.setDetailDays(0);
            })
        }
        .width('100%')
        .margin({ top: 2 })
      }
      .width('100%')
      .padding(16)
      .backgroundColor('#FFFFFF')
      .borderRadius(16)
      .alignItems(HorizontalAlign.Start)

      // 曲线
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text('净值曲线').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1F2937').layoutWeight(1)
          Text('来自快照 + 流水倒推').fontSize(10).fontColor('#B0B5BD')
        }
        .width('100%')
        if (this.dPoints.length > 1) {
          Canvas(this.cctx)
            .width('100%')
            .height(this.chartH)
            .onReady(() => {
              this.chartReady = true;
              this.drawChart();
            })
          Row() {
            Text(this.dPoints.length > 0 ? this.mmdd(this.dPoints[0].date) : '')
              .fontSize(10)
              .fontColor('#B0B5BD')
            Blank()
            Text(this.dPoints.length > 0 ? this.mmdd(this.dPoints[this.dPoints.length - 1].date) : '')
              .fontSize(10)
              .fontColor('#B0B5BD')
          }
          .width('100%')
        } else {
          Text(this.dLoading ? '正在算…' : `${this.scopeWord()}还没有足够的数据画线（至少要有两天）`)
            .fontSize(12)
            .fontColor('#9CA3AF')
            .width('100%')
            .padding({ top: 20, bottom: 20 })
            .textAlign(TextAlign.Center)
        }
        Row({ space: 8 }) {
          Text(`期间收入 ${this.money(this.dIncome)}`).fontSize(11).fontColor('#12A150')
          Text(`期间支出 ${this.money(this.dExpense)}`).fontSize(11).fontColor('#E5484D')
          Blank()
        }
        .width('100%')
      }
      .width('100%')
      .padding(16)
      .backgroundColor('#FFFFFF')
      .borderRadius(16)
      .alignItems(HorizontalAlign.Start)

      // 流水
      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text(`${this.scopeWord()}的流水`).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1F2937')
          Text(`${this.dTotal} 笔`).fontSize(11).fontColor('#9CA3AF')
          Blank()
        }
        .width('100%')

        if (this.dTxns.length === 0) {
          Text(this.dLoading ? '正在读…' : `${this.scopeWord()}还没有流水`)
            .fontSize(12)
            .fontColor('#9CA3AF')
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            .textAlign(TextAlign.Center)
        } else {
          ForEach(this.dTxns, (t: TxnView) => {
            Row({ space: 8 }) {
              Column({ space: 3 }) {
                Text(t.peer !== '' ? t.peer : (t.desc !== '' ? t.desc : t.categoryName))
                  .fontSize(13)
                  .fontColor('#1F2937')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(`${this.mmdd(t.occurredDate)} · ${t.accountName} · ${t.categoryName}`)
                  .fontSize(10)
                  .fontColor('#9CA3AF')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              Text(`${t.direction === 'IN' ? '+' : '-'}${this.money(t.amountCents)}`)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(t.direction === 'IN' ? '#12A150' : '#1F2937')
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
            .onClick(() => {
              this.getUIContext().getRouter().pushUrl({ url: 'pages/TxnEdit', params: { id: t.id } }).catch(() => {
              });
            })
          }, (t: TxnView) => `${t.id}-${t.amountCents}-${t.categoryName}`)

          if (this.dHasMore) {
            Text('加载更多')
              .fontSize(12)
              .fontColor('#2563EB')
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 6, bottom: 2 })
              .onClick(() => {
                this.loadMoreTxns();
              })
          }
        }
      }
      .width('100%')
      .padding(16)
      .backgroundColor('#FFFFFF')
      .borderRadius(16)
      .alignItems(HorizontalAlign.Start)

      Text(`口径：曲线是把${this.detailIds.length === 1 ? '这个账户' : '这个类别里'}「计入净值」的${this.detailIds.length === 1 ? '' : '账户合起来'}算的，资产按余额 + 市值，负债按余额取负；有快照的日子用快照，没有的按流水倒推。`)
        .fontSize(11)
        .fontColor('#9CA3AF')
        .width('100%')
        .padding({ left: 4, right: 4 })
    }
    .width('100%')
  }

  @Builder
  assetRow(it: AssetItem, withBar: boolean, showType: boolean, clickable: boolean) {
    Column({ space: 5 }) {
      Row({ space: 6 }) {
        Column({ space: 2 }) {
          Row({ space: 5 }) {
            Text(it.name)
              .fontSize(14)
              .fontColor(it.includeInNet ? '#1F2937' : '#9CA3AF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (it.isLiability) {
              Text('负债')
                .fontSize(10)
                .fontColor('#E5484D')
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .borderRadius(4)
                .backgroundColor('#FDECEE')
            }
            if (!it.includeInNet) {
              Text('不计入')
                .fontSize(10)
                .fontColor('#9CA3AF')
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .borderRadius(4)
                .backgroundColor('#F0F1F3')
            }
          }
          if (showType) {
            Text(it.typeName)
              .fontSize(11)
              .fontColor('#9CA3AF')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.money(it.amountCents))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(!it.includeInNet ? '#9CA3AF' : (it.isLiability ? '#E5484D' : '#1F2937'))
      }
      .width('100%')

      if (withBar && it.includeInNet) {
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(3)
            .borderRadius(1.5)
            .backgroundColor('#F0F1F3')
          Row()
            .width(this.barWidth(it.amountCents))
            .height(3)
            .borderRadius(1.5)
            .backgroundColor(it.isLiability ? '#F3AEB2' : it.typeColor)
        }
        .width('100%')
        .height(3)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      if (clickable) {
        this.openDetail(it.name, it.typeColor, it.amountCents, [it.id]);
      }
    })
  }

  @Builder
  summaryCard() {
    Column({ space: 10 }) {
      Text('净资产')
        .fontSize(13)
        .fontColor('#8C8C8C')
        .width('100%')
      Text(this.money(this.netCents))
        .fontSize(32)
        .fontWeight(FontWeight.Bold)
        .fontColor('#1F2937')
        .width('100%')
      Row({ space: 6 }) {
        Column({ space: 3 }) {
          Text('总资产').fontSize(11).fontColor('#9CA3AF')
          Text(this.money(this.assetsCents)).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#2563EB')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Column({ space: 3 }) {
          Text('总负债').fontSize(11).fontColor('#9CA3AF')
          Text(this.money(-this.liabCents)).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#E5484D')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Column({ space: 3 }) {
          Text('计入账户').fontSize(11).fontColor('#9CA3AF')
          Text(`${this.counted} 个`).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#4B5563')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 2 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  overviewList() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Text('账户明细').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1F2937').layoutWeight(1)
        Text('按金额从大到小').fontSize(11).fontColor('#9CA3AF')
        Text('管理 ›')
          .fontSize(12)
          .fontColor('#2563EB')
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Manage' });
          })
      }
      .width('100%')

      if (this.items.length === 0) {
        Text('还没有账户，先去「管理」里加一个')
          .fontSize(12)
          .fontColor('#9CA3AF')
          .width('100%')
      } else {
        ForEach(this.items, (it: AssetItem) => {
          this.assetRow(it, true, true, true)
        }, (it: AssetItem) => `${it.id}-${it.amountCents}`)
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  groupIds(g: AssetGroup): number[] {
    const ids: number[] = [];
    for (let i = 0; i < g.items.length; i++) {
      ids.push(g.items[i].id);
    }
    return ids;
  }

  @Builder
  groupCard(g: AssetGroup) {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Row()
          .width(3)
          .height(14)
          .borderRadius(1.5)
          .backgroundColor(g.color)
        Text(g.typeName).fontSize(14).fontWeight(FontWeight.Medium).fontColor('#1F2937')
        Text(`${g.count} 个账户`).fontSize(11).fontColor('#9CA3AF')
        Blank()
        Text(this.money(g.totalCents))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(g.totalCents < 0 ? '#E5484D' : '#1F2937')
        Text('查看 ›')
          .fontSize(12)
          .fontColor('#2563EB')
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        this.openDetail(g.typeName, g.color, g.totalCents, this.groupIds(g));
      })

      ForEach(g.items, (it: AssetItem) => {
        this.assetRow(it, false, false, true)
      }, (it: AssetItem) => `${it.id}-${it.amountCents}`)
    }
    .width('100%')
    .padding(16)
    .backgroundColor('#FFFFFF')
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  modePill(label: string, key: string) {
    Text(label)
      .fontSize(12)
      .fontColor(this.mode === key ? '#FFFFFF' : '#4B5563')
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(15)
      .backgroundColor(this.mode === key ? '#2563EB' : '#EDEEF0')
      .onClick(() => {
        this.mode = key;
      })
  }

  build() {
    Column() {
      Row() {
        Text('‹ 返回')
          .fontSize(15)
          .fontColor('#2563EB')
          .onClick(() => {
            if (this.detailTitle !== '') {
              this.closeDetail();
            } else {
              this.getUIContext().getRouter().back();
            }
          })
        Text(this.detailTitle !== '' ? this.detailTitle : '我的资产')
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
          if (this.detailTitle !== '') {
            this.detailView()
          } else {
            Row({ space: 8 }) {
              Text('查看方式').fontSize(12).fontColor('#6B7280')
              this.modePill('总览', 'overview')
              this.modePill('按类别', 'category')
            }
            .width('100%')

            this.summaryCard()

            if (this.mode === 'overview') {
              this.overviewList()
            } else {
              if (this.groups.length === 0) {
                Column() {
                  Text('还没有账户，先去「管理」里加一个')
                    .fontSize(12)
                    .fontColor('#9CA3AF')
                }
                .width('100%')
                .padding(16)
                .backgroundColor('#FFFFFF')
                .borderRadius(16)
              } else {
                ForEach(this.groups, (g: AssetGroup) => {
                  this.groupCard(g)
                }, (g: AssetGroup) => `${g.type}-${g.totalCents}-${g.count}`)
              }
              Text('想整理账户或改类型，去「管理 ›」')
                .fontSize(12)
                .fontColor('#2563EB')
                .width('100%')
                .textAlign(TextAlign.End)
                .onClick(() => {
                  this.getUIContext().getRouter().pushUrl({ url: 'pages/Manage' });
                })
            }

            Text('口径：资产 = 账户余额 + 投资市值，负债只按余额扣；只有勾了「计入净值」的账户参与上面三个数。点某个类别或某个账户，可以看它自己的净值曲线和流水。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding({ left: 4, right: 4 })
          }
        }
        .width('100%')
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
