import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { DBManager, MonthSummary, BudgetOverview, CategoryBudget, NetPoint, NetSeries, RecurringRow } from '../data/DBManager';
import { AccountRow, CategoryRow, Direction, ParsedBill, TxnView } from '../data/Models';
import { ShareInbox, IncomingShare } from '../data/ShareInbox';
import { AutoBook, AutoConfig } from '../data/AutoBook';
import { QuickCapture } from '../data/QuickCapture';
import { ShotBank } from '../data/ShotBank';

@Entry
@Component
struct Index {
  @State netWorthCents: number = 0;
  @State incomeCents: number = 0;
  @State expenseCents: number = 0;
  @State txns: TxnView[] = [];
  @State categories: CategoryRow[] = [];
  @State accounts: AccountRow[] = [];
  @State netMini: NetPoint[] = [];

  // 本月预算摘要
  @State budgetLimit: number = 0;
  @State budgetSpent: number = 0;
  @State budgetTop: CategoryBudget[] = [];
  @State budgetStyle: string = 'fill';
  @State backupNeedsExport: boolean = false;
  // 金额隐身：全局开关，存在 AppStorage 里，各页面共用一个值
  @StorageLink('hideAmount') hideAmount: boolean = true;

  // 录入区状态
  @State entryDirection: string = Direction.OUT;
  @State amountText: string = '';
  @State noteText: string = '';
  // 记一笔的时间：0 表示用「此刻」，补记旧账时点开可以选到秒
  @State entryAt: number = 0;
  @State categoryIndex: number = 0;
  @State accountIndex: number = 0;
  @State saving: boolean = false;
  @State capturing: boolean = false;
  // 极速记账：默认关，开了就直接从相册取最近 24 小时的截图认，状态跟着账本存
  @State fastBook: boolean = false;

  // 账户余额校准状态
  @State editingId: number = 0;
  @State editText: string = '';
  // 校准输入框控制器：点开时全选旧值，直接输入新数字即可整体覆盖
  private calibCtrl: TextInputController = new TextInputController();
  // 首页迷你曲线：Canvas 手绘，onReady 与数据到位后各重绘一次
  private miniReady: boolean = false;
  private miniSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private miniCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.miniSettings);

  @State topInset: number = 0;
  @State dataReady: boolean = false;
  @State pending: number = 0;
  // 本月到日子、还没生成的固定支出
  @State dueItems: RecurringRow[] = [];

  private period: string = '';

  aboutToAppear(): void {
    const now = new Date();
    this.period = `${now.getFullYear()}-${(now.getMonth() + 1).toString().padStart(2, '0')}`;
    this.measureSafeArea();
    this.loadAll();
    this.loadFastPref();
  }

  /** 鸿蒙默认让内容顶到状态栏下面，这里取一次状态栏高度补上 */
  measureSafeArea(): void {
    window.getLastWindow(this.getUIContext().getHostContext() as common.Context).then((win: window.Window) => {
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(area.topRect.height);
    }).catch(() => {
      this.topInset = 0;
    });
  }

  onPageShow(): void {
    // 从导入页返回时刷新
    this.loadAll();
    // 别处分享过来的账单：收下后直接跳到识别页
    this.consumeShare();
    // 桌面卡片/快捷方式点的：开识别页，自己去读剪贴板
    this.consumeAuto();
  }

  async consumeAuto(): Promise<void> {
    if (!ShareInbox.takeAuto()) {
      return;
    }
    const cfg: AutoConfig = await AutoBook.loadConfig();
    if (!cfg.enabled) {
      this.getUIContext().getPromptAction().showToast({ message: '自动记账已关，去「自动记账」页打开再试' });
      return;
    }
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AutoCapture',
      params: { text: '', imageUri: '', mode: 'auto' }
    }).catch(() => {
    });
  }

  async consumeShare(): Promise<void> {
    const inc: IncomingShare | null = ShareInbox.take();
    if (inc === null) {
      return;
    }
    const cfg: AutoConfig = await AutoBook.loadConfig();
    if (!cfg.enabled) {
      this.getUIContext().getPromptAction().showToast({ message: '自动记账已关，去「自动记账」页打开再试' });
      return;
    }
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AutoCapture',
      params: { text: inc.text, imageUri: inc.imageUri }
    }).catch(() => {
    });
  }

  async loadAll(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    const summary: MonthSummary = await DBManager.monthSummary(this.period);
    this.incomeCents = summary.incomeCents;
    this.expenseCents = summary.expenseCents;
    this.netWorthCents = await DBManager.netWorth();
    // 每天留一份净资产快照，顺便取近 30 天做首页迷你曲线
    await DBManager.writeDailySnapshot();
    const series: NetSeries = await DBManager.netSeries(30);
    this.netMini = series.points;
    this.categories = await DBManager.listCategories();
    this.accounts = await DBManager.listAccounts();
    this.txns = await DBManager.recentTxns(30);
    this.pending = await DBManager.pendingCount();
    this.dueItems = await DBManager.dueRecurring(this.period, new Date().getDate());

    const now = new Date();
    const last = new Date(now.getFullYear(), now.getMonth() - 1, 1);
    const lastPeriod = `${last.getFullYear()}-${(last.getMonth() + 1).toString().padStart(2, '0')}`;
    const ov: BudgetOverview = await DBManager.budgetOverview(this.period, lastPeriod);
    this.budgetLimit = ov.totalLimitCents;
    this.budgetSpent = ov.totalSpentCents;
    const top: CategoryBudget[] = [];
    const withLimit: CategoryBudget[] = [];
    for (let i = 0; i < ov.items.length; i++) {
      if (ov.items[i].limitCents > 0) {
        withLimit.push(ov.items[i]);
      }
    }
    withLimit.sort((a: CategoryBudget, b: CategoryBudget) => {
      return (b.spentCents / b.limitCents) - (a.spentCents / a.limitCents);
    });
    for (let i = 0; i < withLimit.length && i < 3; i++) {
      top.push(withLimit[i]);
    }
    this.budgetTop = top;

    const style = await DBManager.getPref('budget_bar_style');
    this.budgetStyle = (style === 'battery' || style === 'fill') ? style : 'fill';

    // 超过 7 天没导出到手机外，就在「备份」按钮上挂个提醒
    const le = await DBManager.getPref('last_export_at');
    this.backupNeedsExport = le === '' ||
      (Date.now() - Number.parseInt(le, 10)) >= 7 * 86400000;

    this.dataReady = true;
    this.drawMini();
  }

  /** 只取时分，首页最近流水上用 */
  hm(at: number): string {
    const d = new Date(at);
    return `${d.getHours().toString().padStart(2, '0')}:${d.getMinutes().toString().padStart(2, '0')}`;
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

  /** 当前方向下可选的分类 */
  visibleCategories(): CategoryRow[] {
    const kind = this.entryDirection === Direction.IN ? 'income' : 'expense';
    const list: CategoryRow[] = [];
    for (let i = 0; i < this.categories.length; i++) {
      if (this.categories[i].kind === kind) {
        list.push(this.categories[i]);
      }
    }
    return list;
  }

  categoryOptions(): SelectOption[] {
    const opts: SelectOption[] = [];
    const list = this.visibleCategories();
    for (let i = 0; i < list.length; i++) {
      opts.push({ value: list[i].name });
    }
    return opts;
  }

  /** 下拉当前显示的分类名（Select 首次渲染时 options 还是空的，靠它兜底显示） */
  currentCategoryName(): string {
    const list = this.visibleCategories();
    if (list.length === 0) {
      return '分类';
    }
    const i = Math.min(this.categoryIndex, list.length - 1);
    return list[i].name;
  }

  currentAccountName(): string {
    if (this.accounts.length === 0) {
      return '账户';
    }
    const i = Math.min(this.accountIndex, this.accounts.length - 1);
    return this.accounts[i].name;
  }

  accountOptions(): SelectOption[] {    const opts: SelectOption[] = [];
    for (let i = 0; i < this.accounts.length; i++) {
      opts.push({ value: this.accounts[i].name });
    }
    return opts;
  }

  async save(): Promise<void> {
    if (this.saving) {
      return;
    }
    const amount = Number.parseFloat(this.amountText);
    if (Number.isNaN(amount) || amount <= 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入正确的金额' });
      return;
    }
    const cats = this.visibleCategories();
    if (cats.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '没有可用分类' });
      return;
    }
    if (this.accounts.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '没有可用账户' });
      return;
    }
    this.saving = true;
    try {
      const cents = Math.round(amount * 100);
      const catId = cats[Math.min(this.categoryIndex, cats.length - 1)].id;
      const accId = this.accounts[Math.min(this.accountIndex, this.accounts.length - 1)].id;
      const at = this.entryAt > 0 ? this.entryAt : Date.now();
      const ok = await DBManager.addManualTxn(this.entryDirection, cents, catId, accId, this.noteText, at);
      if (!ok) {
        this.getUIContext().getPromptAction().showToast({ message: '刚记过一笔一样的，没重复记' });
        return;
      }
      this.amountText = '';
      this.noteText = '';
      this.entryAt = 0;
      await this.loadAll();
      this.getUIContext().getPromptAction().showToast({ message: '已记一笔' });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `保存失败: ${e.message}` });
    } finally {
      this.saving = false;
    }
  }

  /** 记一笔的时间标签：没改过就是「此刻」 */
  entryAtLabel(): string {
    if (this.entryAt <= 0) {
      return '此刻';
    }
    const d = new Date(this.entryAt);
    const mm = (d.getMonth() + 1).toString().padStart(2, '0');
    const dd = d.getDate().toString().padStart(2, '0');
    const hh = d.getHours().toString().padStart(2, '0');
    const mi = d.getMinutes().toString().padStart(2, '0');
    const ss = d.getSeconds().toString().padStart(2, '0');
    return `${mm}-${dd} ${hh}:${mi}:${ss}`;
  }

  /** 点时间标签：先问「现在还是挑时间」，挑时间就依次弹日期、时分秒 */
  pickEntryAt(): void {
    this.getUIContext().showAlertDialog({
      title: '记账时间',
      message: '默认记成此刻。补记旧账的话，挑成账单上的时间，之后导入账单才不会重复记。',
      autoCancel: true,
      primaryButton: {
        value: '用此刻',
        action: () => {
          this.entryAt = 0;
        }
      },
      secondaryButton: {
        value: '挑时间',
        action: () => {
          this.pickEntryDate();
        }
      }
    });
  }

  private pickEntryDate(): void {
    const base = this.entryAt > 0 ? new Date(this.entryAt) : new Date();
    this.getUIContext().showDatePickerDialog({
      start: new Date(2000, 0, 1),
      end: new Date(2100, 11, 31),
      selected: base,
      onDateAccept: (value: Date) => {
        this.pickEntryClock(value, base.getHours(), base.getMinutes(), base.getSeconds());
      }
    });
  }

  private pickEntryClock(day: Date, hh: number, mi: number, ss: number): void {
    const hours: string[] = [];
    const mins: string[] = [];
    const secs: string[] = [];
    for (let i = 0; i < 24; i++) {
      hours.push(i.toString().padStart(2, '0'));
    }
    for (let i = 0; i < 60; i++) {
      mins.push(i.toString().padStart(2, '0'));
      secs.push(i.toString().padStart(2, '0'));
    }
    this.getUIContext().showTextPickerDialog({
      range: [hours, mins, secs],
      selected: [hh, mi, ss],
      onAccept: (v: TextPickerResult) => {
        const idx = v.index as number[];
        if (idx === undefined || idx === null || idx.length < 3) {
          return;
        }
        const d = new Date(day.getFullYear(), day.getMonth(), day.getDate(), idx[0], idx[1], idx[2]);
        this.entryAt = d.getTime();
      }
    });
  }

  /** 读极速记账开关（上次留的状态，和金额隐身不一样，这个会记住） */
  async loadFastPref(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await DBManager.init(ctx);
      this.fastBook = await ShotBank.isFastOn();
    } catch (err) {
    }
  }

  async setFastBook(on: boolean): Promise<void> {
    this.fastBook = on;
    try {
      await ShotBank.setFastOn(on);
      this.getUIContext().getPromptAction().showToast({
        message: on ? '极速记账已开：点卡片直接认最近 24 小时的截图' : '极速记账已关：点卡片还是先选来源'
      });
    } catch (err) {
    }
  }

  /** 点「识别一笔账单」：极速开着就直接去认截图，否则先问从哪儿取 */
  onCaptureTap(): void {
    if (this.capturing) {
      return;
    }
    if (this.fastBook) {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/FastShots' });
      return;
    }
    this.openCaptureMenu();
  }

  /** 「记一笔」卡上的识别入口：先选账单从哪儿来 */
  openCaptureMenu(): void {
    if (this.capturing) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '识别一笔账单',
      message: '从剪贴板取账单文字，或挑一张账单截图识别。识别全在本机做，不联网。',
      autoCancel: true,
      primaryButton: {
        value: '剪贴板',
        action: () => {
          this.captureFrom('clip');
        }
      },
      secondaryButton: {
        value: '图片',
        action: () => {
          this.openImageMenu();
        }
      }
    });
  }

  /** 图从哪儿取：相册，还是「文件」里下载、聊天保存的截图 */
  openImageMenu(): void {
    if (this.capturing) {
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '从哪儿取这张图',
      message: '「文件」里找下载、聊天里保存的账单截图，或者直接在相册里挑。',
      autoCancel: true,
      primaryButton: {
        value: '文件',
        action: () => {
          this.captureFrom('file');
        }
      },
      secondaryButton: {
        value: '相册',
        action: () => {
          this.captureFrom('shot');
        }
      }
    });
  }

  /** 取字 → 解析 → 填进这张表单，人核对后再点保存 */
  async captureFrom(source: string): Promise<void> {
    if (this.capturing) {
      return;
    }
    this.capturing = true;
    let text = '';
    if (source === 'clip') {
      text = await QuickCapture.readClipboard();
    } else if (source === 'file') {
      text = await QuickCapture.pickFileAndOcr();
    } else {
      text = await QuickCapture.pickAndOcr();
    }
    if (text.trim() === '') {
      this.capturing = false;
      this.getUIContext().getPromptAction().showToast({
        message: source === 'clip' ? '剪贴板里没有账单文字' : '这张图没读出文字，换一张试试'
      });
      return;
    }
    const bill: ParsedBill | null = await AutoBook.parse(text);
    this.capturing = false;
    if (bill === null) {
      this.getUIContext().getPromptAction().showToast({ message: '这段文字没认出金额，手动填一下' });
      return;
    }
    this.applyBill(bill);
    this.getUIContext().getPromptAction().showToast({ message: '已识别，核对一下再点保存' });
  }

  /** 把识别结果铺到录入区（分类/账户按 id 对上现有的下拉项） */
  applyBill(bill: ParsedBill): void {
    this.entryDirection = bill.direction === Direction.IN ? Direction.IN : Direction.OUT;
    this.amountText = this.yuanText(bill.amountCents);

    const cats = this.visibleCategories();
    let ci = 0;
    for (let i = 0; i < cats.length; i++) {
      if (cats[i].id === bill.categoryId) {
        ci = i;
        break;
      }
    }
    this.categoryIndex = ci;

    let ai = 0;
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].id === bill.accountId) {
        ai = i;
        break;
      }
    }
    this.accountIndex = ai;

    if (bill.peer !== '' && this.noteText.trim() === '') {
      this.noteText = bill.peer;
    }
  }

  yuanText(cents: number): string {
    const abs = Math.abs(cents);
    const yuan = Math.floor(abs / 100);
    const fen = (abs % 100).toString().padStart(2, '0');
    return `${yuan}.${fen}`;
  }

  assetRows(): AccountRow[] {
    const out: AccountRow[] = [];
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].isLiability === 0) {
        out.push(this.accounts[i]);
      }
    }
    return out;
  }

  liabilityRows(): AccountRow[] {
    const out: AccountRow[] = [];
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].isLiability === 1) {
        out.push(this.accounts[i]);
      }
    }
    return out;
  }

  /** 保存校准后的余额 */
  async saveBalance(id: number): Promise<void> {
    const v = Number.parseFloat(this.editText);
    if (Number.isNaN(v) || v < 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入正确的余额' });
      return;
    }
    try {
      await DBManager.setAccountBalance(id, Math.round(v * 100), '手动校准');
      this.editingId = 0;
      await this.loadAll();
      this.getUIContext().getPromptAction().showToast({ message: '余额已更新' });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `更新失败: ${e.message}` });
    }
  }

  miniRising(): boolean {
    if (this.netMini.length < 2) {
      return true;
    }
    return this.netMini[this.netMini.length - 1].netCents >= this.netMini[0].netCents;
  }

  /**
   * 首页迷你折线。
   * 早先用 31 根空 Row 当柱子，实际渲染出来只有一条虚线，
   * 改成 Canvas 直接画折线 + 浅色面积，跟净值页保持同一套画法。
   */
  drawMini(): void {
    const c = this.miniCtx;
    const w = this.miniCtx.width;
    const h = this.miniCtx.height;
    if (!this.miniReady || w <= 0 || h <= 0 || this.netMini.length < 2) {
      return;
    }
    c.clearRect(0, 0, w, h);
    let min = this.netMini[0].netCents;
    let max = min;
    for (let i = 1; i < this.netMini.length; i++) {
      const v = this.netMini[i].netCents;
      if (v < min) {
        min = v;
      }
      if (v > max) {
        max = v;
      }
    }
    const span = max - min;
    const padY = 3;
    const usable = h - padY * 2;
    const step = w / (this.netMini.length - 1);
    const rising = this.miniRising();
    const line = rising ? '#7FA8EC' : '#EE9AA0';
    const fill = rising ? 'rgba(127,168,236,0.16)' : 'rgba(238,154,160,0.16)';

    c.beginPath();
    for (let i = 0; i < this.netMini.length; i++) {
      const x = i * step;
      const y = span <= 0 ? padY + usable / 2 :
        padY + usable * (1 - (this.netMini[i].netCents - min) / span);
      if (i === 0) {
        c.moveTo(x, y);
      } else {
        c.lineTo(x, y);
      }
    }
    c.strokeStyle = line;
    c.lineWidth = 1.6;
    c.lineJoin = 'round';
    c.stroke();

    // 沿折线补一层很淡的面积，让卡面不至于太空
    c.lineTo(w, h);
    c.lineTo(0, h);
    c.closePath();
    c.fillStyle = fill;
    c.fill();
  }

  @Builder
  miniChart() {
    Canvas(this.miniCtx)
      .layoutWeight(1)
      .height(34)
      .onReady(() => {
        this.miniReady = true;
        this.drawMini();
      })
      .onClick(() => {
        this.getUIContext().getRouter().pushUrl({ url: 'pages/NetWorth' });
      })
  }

  @Builder
  moneyCard() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text('净资产').fontSize(13).fontColor('#8C8C8C').layoutWeight(1)
        Button('流水 ›')
          .fontSize(12)
          .height(28)
          .padding({ left: 10, right: 10 })
          .backgroundColor('#EDEEF0')
          .fontColor('#4B5563')
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Txns' });
          })
        Button('曲线 ›')
          .fontSize(12)
          .height(28)
          .padding({ left: 10, right: 10 })
          .backgroundColor('#EDEEF0')
          .fontColor('#4B5563')
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/NetWorth' });
          })
        Button('资产 ›')
          .fontSize(12)
          .height(28)
          .padding({ left: 10, right: 10 })
          .backgroundColor('#EDEEF0')
          .fontColor('#4B5563')
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Assets' });
          })
        Button(this.backupNeedsExport ? '备份 !' : '备份')
          .fontSize(12)
          .height(28)
          .padding({ left: 10, right: 10 })
          .backgroundColor(this.backupNeedsExport ? '#FDECEC' : '#EEF2FF')
          .fontColor(this.backupNeedsExport ? '#E5484D' : '#2563EB')
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Backup' });
          })
      }
      .width('100%')
      Row() {
        Text(this.money(this.netWorthCents))
          .fontSize(32)
          .fontWeight(FontWeight.Bold)
          .fontColor('#1F2937')
          .layoutWeight(1)
        Text(this.hideAmount ? '🙈' : '👁')
          .fontSize(18)
          .fontColor('#B0B5BD')
          .padding({ left: 8, right: 2, top: 4, bottom: 4 })
          .onClick(() => {
            this.hideAmount = !this.hideAmount;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.netMini.length > 1) {
        Row({ space: 6 }) {
          this.miniChart()
          Text('近30天')
            .fontSize(10)
            .fontColor('#B0B5BD')
            .width(38)
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)
        .margin({ top: 2 })
      }
      Row({ space: 24 }) {
        Column({ space: 2 }) {
          Text('本月收入').fontSize(12).fontColor('#8C8C8C')
          Text(this.money(this.incomeCents)).fontSize(16).fontColor('#12A150')
        }
        Column({ space: 2 }) {
          Text('本月支出').fontSize(12).fontColor('#8C8C8C')
          Text(this.money(this.expenseCents)).fontSize(16).fontColor('#E5484D')
        }
        Column({ space: 2 }) {
          Text('本月结余').fontSize(12).fontColor('#8C8C8C')
          Text(this.money(this.incomeCents - this.expenseCents)).fontSize(16).fontColor('#1F2937')
        }
      }
      .width('100%')
      .margin({ top: 6 })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor(Color.White)
  }

  budgetColor(spent: number, limit: number): string {
    if (limit <= 0) {
      return '#D6DAE0';
    }
    if (spent > limit) {
      return '#E5484D';
    }
    if (this.budgetStyle === 'battery') {
      const left = (limit - spent) / limit;
      if (left > 0.2) {
        return '#12A150';
      }
      if (left > 0.1) {
        return '#E5A100';
      }
      return '#E5484D';
    }
    const used = spent / limit;
    if (used >= 1) {
      return '#E5484D';
    }
    if (used >= 0.8) {
      return '#E5A100';
    }
    return '#2563EB';
  }

  budgetWidth(spent: number, limit: number): string {
    if (limit <= 0) {
      return '0%';
    }
    const filled = this.budgetStyle === 'battery' ?
      (limit - spent > 0 ? limit - spent : 0) : spent;
    const v = Math.min(filled / limit * 100, 100);
    return `${v.toFixed(1)}%`;
  }

  @Builder
  budgetCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('本月预算').fontSize(13).fontColor('#8C8C8C').layoutWeight(1)
        Text(this.budgetLimit > 0 ? '调整 ›' : '去设额度 ›')
          .fontSize(12)
          .fontColor('#2563EB')
      }
      .width('100%')

      if (this.budgetLimit > 0) {
        Row({ space: 4 }) {
          Text(this.budgetStyle === 'battery' ?
            this.money(this.budgetLimit - this.budgetSpent > 0 ? this.budgetLimit - this.budgetSpent : 0) :
            this.money(this.budgetSpent))
            .fontSize(20)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.budgetSpent > this.budgetLimit ? '#E5484D' : '#1F2937')
          Text(this.budgetStyle === 'battery' ? '还能花' : '已花')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .margin({ right: 4 })
          Text(`/ ${this.money(this.budgetLimit)}`)
            .fontSize(12)
            .fontColor('#9CA3AF')
            .layoutWeight(1)
          if (this.budgetSpent > this.budgetLimit) {
            Text(`超 ${this.money(this.budgetSpent - this.budgetLimit)}`)
              .fontSize(12)
              .fontColor('#E5484D')
          } else if (this.budgetStyle !== 'battery') {
            Text(`剩 ${this.money(this.budgetLimit - this.budgetSpent)}`)
              .fontSize(12)
              .fontColor('#9CA3AF')
          }
        }
        .width('100%')

        Stack({ alignContent: Alignment.Start }) {
          Row().width('100%').height(6).borderRadius(3).backgroundColor('#F0F1F3')
          Row()
            .width(this.budgetWidth(this.budgetSpent, this.budgetLimit))
            .height(6)
            .borderRadius(3)
            .backgroundColor(this.budgetColor(this.budgetSpent, this.budgetLimit))
        }
        .width('100%')
        .height(6)
      }

      if (this.budgetTop.length > 0) {
        ForEach(this.budgetTop, (item: CategoryBudget) => {
          Row({ space: 8 }) {
            Text(item.name).fontSize(11).fontColor('#6B7280').width(56)
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(4)
                .borderRadius(2)
                .backgroundColor(item.spentCents > item.limitCents ? '#FDECEE' : '#F0F1F3')
              Row()
                .width(this.budgetWidth(item.spentCents, item.limitCents))
                .height(4)
                .borderRadius(2)
                .backgroundColor(this.budgetColor(item.spentCents, item.limitCents))
            }
            .layoutWeight(1)
            .height(4)
            Text(item.spentCents > item.limitCents ?
              `超 ${this.money(item.spentCents - item.limitCents)}` :
              (this.budgetStyle === 'battery' ? `余 ${this.money(item.limitCents - item.spentCents)}` :
                this.money(item.spentCents)))
              .fontSize(11)
              .fontColor(this.budgetColor(item.spentCents, item.limitCents))
          }
          .width('100%')
        }, (item: CategoryBudget) => `${item.categoryId}-${item.spentCents}-${item.limitCents}`)
      } else if (this.budgetLimit > 0) {
        Text('分类额度还没设，进去设几个更细的')
          .fontSize(11)
          .fontColor('#B0B5BD')
          .width('100%')
      } else {
        Text('还没设预算。设一个总额度，超了首页会标红。')
          .fontSize(12)
          .fontColor('#9CA3AF')
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor(Color.White)
    .onClick(() => {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/Budget' });
    })
  }

  @Builder
  accountRow(acc: AccountRow) {
    Column() {
      Row({ space: 8 }) {
        Text(acc.name)
          .fontSize(14)
          .fontColor('#1F2937')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.money(acc.balanceCents))
          .fontSize(14)
          .fontColor(acc.isLiability === 1 ? '#E5484D' : '#1F2937')
        Text('校准')
          .fontSize(11)
          .fontColor('#2563EB')
      }
      .width('100%')
      .padding({ top: 11, bottom: 11 })
      .onClick(() => {
        if (this.editingId === acc.id) {
          this.editingId = 0;
        } else {
          this.editingId = acc.id;
          this.editText = (acc.balanceCents / 100).toFixed(2);
        }
      })

      if (this.editingId === acc.id) {
        Row({ space: 8 }) {
          TextInput({ text: this.editText, placeholder: '实际余额（元）', controller: this.calibCtrl })
            .type(InputType.NUMBER_DECIMAL)
            .height(40)
            .layoutWeight(1)
            .onClick(() => {
              try {
                this.calibCtrl.setTextSelection(0, this.editText.length);
              } catch (e) {
                // 部分版本不支持时忽略，退回手动编辑
              }
            })
            .onChange((v: string) => {
              this.editText = v;
            })
          Button('保存')
            .height(40)
            .fontSize(13)
            .onClick(() => {
              this.saveBalance(acc.id);
            })
          Button('取消')
            .height(40)
            .fontSize(13)
            .backgroundColor('#F2F3F5')
            .fontColor('#4B5563')
            .onClick(() => {
              this.editingId = 0;
            })
        }
        .width('100%')
        .padding({ bottom: 10 })
      }
    }
    .width('100%')
  }

  @Builder
  accountsCard() {
    Column() {
      Row() {
        Text('我的账户')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1F2937')
          .layoutWeight(1)
        Text('点行可校准余额')
          .fontSize(11)
          .fontColor('#9CA3AF')
        Text('管理 ›')
          .fontSize(12)
          .fontColor('#2563EB')
          .margin({ left: 8 })
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Manage' });
          })
      }
      .width('100%')
      .padding({ bottom: 2 })

      ForEach(this.assetRows(), (acc: AccountRow) => {
        this.accountRow(acc)
      }, (acc: AccountRow) => `asset_${acc.id}-${acc.balanceCents}-${acc.marketValueCents}`)

      if (this.liabilityRows().length > 0) {
        Text('负债')
          .fontSize(12)
          .fontColor('#9CA3AF')
          .width('100%')
          .padding({ top: 8, bottom: 2 })
        ForEach(this.liabilityRows(), (acc: AccountRow) => {
          this.accountRow(acc)
        }, (acc: AccountRow) => `debt_${acc.id}-${acc.balanceCents}`)
      }

      Row({ space: 6 }) {
        Text('⇄')
          .fontSize(14)
          .fontColor('#2563EB')
        Text('内部转账')
          .fontSize(13)
          .fontColor('#2563EB')
      }
      .width('100%')
      .height(38)
      .justifyContent(FlexAlign.Center)
      .borderRadius(10)
      .backgroundColor('#EEF2FF')
      .margin({ top: 10 })
      .onClick(() => {
        this.getUIContext().getRouter().pushUrl({ url: 'pages/Transfer' });
      })
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(Color.White)
  }

  @Builder
  pendingBanner() {
    Row({ space: 6 }) {
      Text('待归类').fontSize(13).fontColor('#B45309')
      Text(`${this.pending} 笔`).fontSize(13).fontWeight(FontWeight.Medium).fontColor('#B45309')
      Text('去处理 →')
        .fontSize(13)
        .fontColor('#2563EB')
        .layoutWeight(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(12)
    .backgroundColor('#FFF7E6')
    .onClick(() => {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/Review' });
    })
  }

  /** 本月到日子的固定支出：列出来，点确认才生成 */
  @Builder
  recurringBanner() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text(`本月 ${this.dueItems.length} 笔固定支出到日子了`)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#3D3000')
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('管理 ›')
          .fontSize(12)
          .fontColor('#2563EB')
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/Recurring' });
          })
      }
      .width('100%')

      Text(this.dueSummary())
        .fontSize(11)
        .fontColor('#8A7A33')
        .width('100%')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      Row({ space: 8 }) {
        Button('全部生成')
          .height(34)
          .fontSize(13)
          .backgroundColor('#2563EB')
          .fontColor(Color.White)
          .onClick(() => {
            this.confirmRunRecurring();
          })
        Text('只提醒，不自动记账')
          .fontSize(11)
          .fontColor('#A89A55')
          .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(14)
    .borderRadius(16)
    .backgroundColor('#FFF9E6')
    .border({ width: 1, color: '#F2E3B0' })
  }

  dueSummary(): string {
    const parts: string[] = [];
    for (let i = 0; i < this.dueItems.length && i < 4; i++) {
      const r = this.dueItems[i];
      parts.push(`${r.name} ${this.money(r.amountCents)}`);
    }
    if (this.dueItems.length > 4) {
      parts.push(`等 ${this.dueItems.length} 项`);
    }
    return parts.join(' · ');
  }

  async confirmRunRecurring(): Promise<void> {
    const lines: string[] = [];
    let total = 0;
    for (let i = 0; i < this.dueItems.length; i++) {
      const r = this.dueItems[i];
      total += r.amountCents;
      lines.push(`${r.name} ${this.money(r.amountCents)}（${r.accountName === '' ? '未设账户' : r.accountName}）`);
    }
    const res = await this.getUIContext().getPromptAction().showDialog({
      title: '生成这几笔？',
      message: `${lines.join('\n')}\n合计 ${this.money(total)}`,
      buttons: [
        { text: '再想想', color: '#6B7280' },
        { text: '生成', color: '#2563EB' }
      ]
    });
    if (res.index !== 1) {
      return;
    }
    const n = await DBManager.runRecurring(this.dueItems, this.period);
    await this.loadAll();
    this.getUIContext().getPromptAction().showToast({ message: `生成 ${n} 笔` });
  }

  /** 识别入口做成独立大按钮，夹在预算卡和记一笔卡之间 */
  @Builder
  captureCard() {
    Row({ space: 12 }) {
      Stack() {
        Text('📷').fontSize(20)
      }
      .width(42)
      .height(42)
      .borderRadius(21)
      .backgroundColor('#EFF6FF')
      .onClick(() => {
        this.onCaptureTap();
      })

      Column({ space: 3 }) {
        Text(this.capturing ? '识别中…' : '识别一笔账单')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1F2937')
        Text(this.fastBook ? '极速开：点一下认最近 24 小时的截图' : '从剪贴板、相册或文件取图，本机识别')
          .fontSize(11)
          .fontColor(this.fastBook ? '#2563EB' : '#9CA3AF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        this.onCaptureTap();
      })

      Row({ space: 6 }) {
        Text('极速')
          .fontSize(11)
          .fontColor(this.fastBook ? '#2563EB' : '#9CA3AF')
        Toggle({ type: ToggleType.Switch, isOn: this.fastBook })
          .width(40)
          .height(24)
          .selectedColor('#2563EB')
          .onChange((on: boolean) => {
            if (on !== this.fastBook) {
              this.setFastBook(on);
            }
          })
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .borderRadius(16)
    .backgroundColor(Color.White)
    .border({ width: 1, color: '#D6E4FF' })
  }

  @Builder
  entryCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('记一笔')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
        Text(this.entryAt <= 0 ? '此刻 ▾' : `${this.entryAtLabel()} ▾`)
          .fontSize(12)
          .fontColor(this.entryAt <= 0 ? '#8C8C8C' : '#2563EB')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(10)
          .backgroundColor(this.entryAt <= 0 ? '#F2F3F5' : '#EEF2FF')
          .onClick(() => {
            this.pickEntryAt();
          })
        Blank()
        Row({ space: 4 }) {
          Text('支出')
            .fontSize(14)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(this.entryDirection === Direction.OUT ? '#E5484D' : '#F2F3F5')
            .fontColor(this.entryDirection === Direction.OUT ? Color.White : '#4B5563')
            .onClick(() => {
              this.entryDirection = Direction.OUT;
              this.categoryIndex = 0;
            })
          Text('收入')
            .fontSize(14)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(this.entryDirection === Direction.IN ? '#12A150' : '#F2F3F5')
            .fontColor(this.entryDirection === Direction.IN ? Color.White : '#4B5563')
            .onClick(() => {
              this.entryDirection = Direction.IN;
              this.categoryIndex = 0;
            })
        }
      }
      .width('100%')

      TextInput({ text: this.amountText, placeholder: '金额（元）' })
        .type(InputType.NUMBER_DECIMAL)
        .height(44)
        .onChange((v: string) => {
          this.amountText = v;
        })

      Row({ space: 10 }) {
        Select(this.categoryOptions())
          .selected(this.categoryIndex)
          .value(this.currentCategoryName())
          .layoutWeight(1)
          .onSelect((index: number) => {
            this.categoryIndex = index;
          })
        Select(this.accountOptions())
          .selected(this.accountIndex)
          .value(this.currentAccountName())
          .layoutWeight(1)
          .onSelect((index: number) => {
            this.accountIndex = index;
          })
      }
      .width('100%')

      TextInput({ text: this.noteText, placeholder: '备注（可空）' })
        .height(44)
        .onChange((v: string) => {
          this.noteText = v;
        })

      Button(this.saving ? '保存中…' : '保存')
        .width('100%')
        .height(44)
        .backgroundColor('#2563EB')
        .fontColor(Color.White)
        .enabled(!this.saving)
        .onClick(() => {
          this.save();
        })
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor(Color.White)
  }

  @Builder
  txnItem(item: TxnView) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(item.peer !== '' ? item.peer : (item.desc !== '' ? item.desc : item.categoryName))
          .fontSize(15)
          .fontColor('#1F2937')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${item.occurredDate} ${this.hm(item.occurredAt)} · ${item.categoryName}${item.accountName !== '' ? ' · ' + item.accountName : ''}`)
          .fontSize(11)
          .fontColor('#9CA3AF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(`${item.direction === Direction.IN ? '+' : '-'}${this.money(item.amountCents).replace('¥', '')}`)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(item.direction === Direction.IN ? '#12A150' : '#1F2937')
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  build() {
    Column() {
      Scroll() {
        Column({ space: 8 }) {
          this.moneyCard()
          this.budgetCard()
          this.captureCard()
          this.entryCard()
          if (this.dueItems.length > 0) {
            this.recurringBanner()
          }
          if (this.pending > 0) {
            this.pendingBanner()
          }
          this.accountsCard()

          Column() {
            Row({ space: 8 }) {
              Text('最近流水').fontSize(14).fontWeight(FontWeight.Medium).fontColor('#4B5563').layoutWeight(1)
              Button('全部 ›')
                .fontSize(12)
                .height(28)
                .padding({ left: 12, right: 12 })
                .backgroundColor('#EDEEF0')
                .fontColor('#4B5563')
                .onClick(() => {
                  this.getUIContext().getRouter().pushUrl({ url: 'pages/Txns' });
                })
              Button('导入 ›')
                .fontSize(12)
                .height(28)
                .padding({ left: 12, right: 12 })
                .backgroundColor('#EEF2FF')
                .fontColor('#2563EB')
                .onClick(() => {
                  this.getUIContext().getRouter().pushUrl({ url: 'pages/Import' });
                })
              Button('自动记账 ›')
                .fontSize(12)
                .height(28)
                .padding({ left: 12, right: 12 })
                .backgroundColor('#12A150')
                .fontColor(Color.White)
                .onClick(() => {
                  this.getUIContext().getRouter().pushUrl({ url: 'pages/AutoBook' });
                })
            }
            .width('100%')
            .padding({ bottom: 4 })

            if (this.txns.length === 0) {
              Text('还没有记录，上面记一笔试试')
                .fontSize(13)
                .fontColor('#9CA3AF')
                .width('100%')
                .padding({ top: 20, bottom: 20 })
                .textAlign(TextAlign.Center)
            } else {
              ForEach(this.txns, (item: TxnView) => {
                Column() {
                  this.txnItem(item)
                  Divider().color('#F0F1F3')
                }
              }, (item: TxnView) => `${item.id}-${item.amountCents}-${item.categoryName}-${item.occurredDate}`)
            }
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)
        }
        .padding({ left: 14, right: 14, top: 4 + this.topInset, bottom: 24 })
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
