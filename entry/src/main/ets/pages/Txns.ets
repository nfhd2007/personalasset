import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { AccountRow, CategoryRow, Direction, TxnView } from '../data/Models';
import { DBManager, MonthBucket, TxnQueryResult } from '../data/DBManager';

/**
 * 流水页：按月筛选 + 关键字搜索 + 收支方向 + 分类 + 账户筛选，滚动分页加载。
 */
@Entry
@Component
struct Txns {
  @StorageLink('hideAmount') hideAmount: boolean = true;
  @State items: TxnView[] = [];
  @State months: MonthBucket[] = [];
  @State month: string = '';
  @State keyword: string = '';
  @State dirFilter: string = '';
  @State catId: number = 0;
  @State accId: number = 0;
  @State catOptions: SelectOption[] = [{ value: '全部分类' }];
  @State accOptions: SelectOption[] = [{ value: '全部账户' }];
  @State catIndex: number = 0;
  @State accIndex: number = 0;
  @State catLabel: string = '全部分类';
  @State accLabel: string = '全部账户';
  @State totalCount: number = 0;
  @State expenseCents: number = 0;
  @State incomeCents: number = 0;
  @State hasMore: boolean = false;
  @State loading: boolean = false;
  @State topInset: number = 0;
  private pageSize: number = 60;
  private cats: CategoryRow[] = [];
  private accs: AccountRow[] = [];
  private firstShow: boolean = true;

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
    this.months = await DBManager.monthList();
    await this.loadFilters();
    await this.reload();
  }

  /** 分类 / 账户下拉的候选项 */
  async loadFilters(): Promise<void> {
    this.cats = await DBManager.listCategories();
    this.accs = await DBManager.listAccounts();
    const catOpts: SelectOption[] = [{ value: '全部分类' }];
    for (let i = 0; i < this.cats.length; i++) {
      catOpts.push({ value: this.cats[i].name });
    }
    const accOpts: SelectOption[] = [{ value: '全部账户' }];
    for (let i = 0; i < this.accs.length; i++) {
      accOpts.push({ value: this.accs[i].name });
    }
    this.catOptions = catOpts;
    this.accOptions = accOpts;
  }

  /** 条件变了就从头查 */
  async reload(): Promise<void> {
    this.loading = true;
    const r: TxnQueryResult = await DBManager.searchTxns(this.month, this.keyword, this.dirFilter, 0, this.pageSize,
      this.catId, this.accId);
    this.items = r.items;
    this.totalCount = r.totalCount;
    this.expenseCents = r.expenseCents;
    this.incomeCents = r.incomeCents;
    this.hasMore = r.hasMore;
    this.loading = false;
  }

  /** 滚到底再追加一页 */
  async loadMore(): Promise<void> {
    if (this.loading || !this.hasMore) {
      return;
    }
    this.loading = true;
    const r: TxnQueryResult = await DBManager.searchTxns(this.month, this.keyword, this.dirFilter,
      this.items.length, this.pageSize, this.catId, this.accId);
    const merged: TxnView[] = this.items;
    for (let i = 0; i < r.items.length; i++) {
      merged.push(r.items[i]);
    }
    this.items = merged;
    this.hasMore = r.hasMore;
    this.loading = false;
  }

  /** 只取时分，让列表上能看出是不是同一时刻记的 */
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

  /** 从编辑页回来后刷新，笔数 / 月份可能都变了 */
  onPageShow(): void {
    if (this.firstShow) {
      this.firstShow = false;
      return;
    }
    this.refresh();
  }

  async refresh(): Promise<void> {
    this.months = await DBManager.monthList();
    await this.reload();
  }

  openEdit(item: TxnView): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/TxnEdit', params: { id: item.id } }).catch(() => {
      this.getUIContext().getPromptAction().showToast({ message: '打不开编辑页' });
    });
  }

  /** 过滤账单里的占位备注（/、-、-- 等） */
  noteText(note: string): string {
    const t = note.trim();
    if (t === '' || t === '/' || t === '-' || t === '--' || t === '——' || t === '无') {
      return '';
    }
    return t;
  }

  monthLabel(m: string): string {
    if (m === '') {
      return '全部月份';
    }
    const parts = m.split('-');
    if (parts.length < 2) {
      return m;
    }
    return `${parts[1]} 月`;
  }

  @Builder
  txnRow(item: TxnView) {
    Column({ space: 2 }) {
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
          if (this.noteText(item.note) !== '') {
            Text(`备注：${this.noteText(item.note)}`)
              .fontSize(10)
              .fontColor('#B0B5BD')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(`${item.direction === Direction.IN ? '+' : '-'}${this.money(item.amountCents).replace('¥', '')}`)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(item.direction === Direction.IN ? '#12A150' : '#1F2937')
      }
      .width('100%')
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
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
        Text('流水')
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

      Column({ space: 10 }) {
        // 搜索框
        Row({ space: 8 }) {
          TextInput({ text: this.keyword, placeholder: '搜交易对方 / 商品 / 备注，也可直接输金额' })
            .height(40)
            .layoutWeight(1)
            .backgroundColor('#F3F4F6')
            .onChange((v: string) => {
              this.keyword = v;
            })
            .onSubmit(() => {
              this.reload();
            })
          Button('搜索')
            .height(40)
            .fontSize(13)
            .backgroundColor('#2563EB')
            .fontColor(Color.White)
            .onClick(() => {
              this.reload();
            })
        }
        .width('100%')

        // 收支方向
        Row({ space: 8 }) {
          Button('全部')
            .height(30)
            .fontSize(12)
            .padding({ left: 14, right: 14 })
            .backgroundColor(this.dirFilter === '' ? '#2563EB' : '#EDEEF0')
            .fontColor(this.dirFilter === '' ? '#FFFFFF' : '#4B5563')
            .onClick(() => {
              this.dirFilter = '';
              this.reload();
            })
          Button('只看支出')
            .height(30)
            .fontSize(12)
            .padding({ left: 14, right: 14 })
            .backgroundColor(this.dirFilter === Direction.OUT ? '#2563EB' : '#EDEEF0')
            .fontColor(this.dirFilter === Direction.OUT ? '#FFFFFF' : '#4B5563')
            .onClick(() => {
              this.dirFilter = Direction.OUT;
              this.reload();
            })
          Button('只看收入')
            .height(30)
            .fontSize(12)
            .padding({ left: 14, right: 14 })
            .backgroundColor(this.dirFilter === Direction.IN ? '#2563EB' : '#EDEEF0')
            .fontColor(this.dirFilter === Direction.IN ? '#FFFFFF' : '#4B5563')
            .onClick(() => {
              this.dirFilter = Direction.IN;
              this.reload();
            })
        }
        .width('100%')

        // 月份横向滚动
        Scroll() {
          Row({ space: 8 }) {
            Button('全部月份')
              .height(30)
              .fontSize(12)
              .padding({ left: 14, right: 14 })
              .backgroundColor(this.month === '' ? '#2563EB' : '#EDEEF0')
              .fontColor(this.month === '' ? '#FFFFFF' : '#4B5563')
              .onClick(() => {
                this.month = '';
                this.reload();
              })
            ForEach(this.months, (m: MonthBucket) => {
              Button(`${this.monthLabel(m.month)} · ${m.count}`)
                .height(30)
                .fontSize(12)
                .padding({ left: 14, right: 14 })
                .backgroundColor(this.month === m.month ? '#2563EB' : '#EDEEF0')
                .fontColor(this.month === m.month ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.month = m.month;
                  this.reload();
                })
            }, (m: MonthBucket) => `${m.month}-${m.count}`)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')

        // 分类 / 账户
        Row({ space: 8 }) {
          Select(this.catOptions)
            .height(32)
            .font({ size: 12 })
            .optionFont({ size: 13 })
            .selectedOptionFont({ size: 12 })
            .selected(this.catIndex)
            .value(this.catLabel)
            .backgroundColor(this.catId === 0 ? '#EDEEF0' : '#E6EEFF')
            .fontColor(this.catId === 0 ? '#4B5563' : '#2563EB')
            .layoutWeight(1)
            .onSelect((index: number, value: string) => {
              this.catIndex = index;
              this.catLabel = index === 0 ? '全部分类' : this.cats[index - 1].name;
              this.catId = index === 0 ? 0 : this.cats[index - 1].id;
              this.reload();
            })
          Select(this.accOptions)
            .height(32)
            .font({ size: 12 })
            .optionFont({ size: 13 })
            .selectedOptionFont({ size: 12 })
            .selected(this.accIndex)
            .value(this.accLabel)
            .backgroundColor(this.accId === 0 ? '#EDEEF0' : '#E6EEFF')
            .fontColor(this.accId === 0 ? '#4B5563' : '#2563EB')
            .layoutWeight(1)
            .onSelect((index: number, value: string) => {
              this.accIndex = index;
              this.accLabel = index === 0 ? '全部账户' : this.accs[index - 1].name;
              this.accId = index === 0 ? 0 : this.accs[index - 1].id;
              this.reload();
            })
        }
        .width('100%')

        // 汇总条
        Text(`${this.totalCount} 笔 · 支出 ${this.money(this.expenseCents)} · 收入 ${this.money(this.incomeCents)}`)
          .fontSize(11)
          .fontColor('#6B7280')
          .width('100%')
      }
      .width('100%')
      .padding({ left: 14, right: 14, bottom: 8 })

      List({ space: 0 }) {
        if (this.items.length === 0 && !this.loading) {
          ListItem() {
            Column({ space: 6 }) {
              Text('没有符合条件的流水')
                .fontSize(14)
                .fontColor('#9CA3AF')
              Text('换个关键字或月份试试')
                .fontSize(12)
                .fontColor('#C0C4CB')
            }
            .width('100%')
            .padding({ top: 60, bottom: 60 })
          }
        }
        ForEach(this.items, (item: TxnView) => {
          ListItem() {
            Column() {
              this.txnRow(item)
              Divider().color('#F0F1F3')
            }
            .padding({ left: 16, right: 16 })
          }
          .onClick(() => {
            this.openEdit(item);
          })
        }, (item: TxnView) =>
        `${item.id}-${item.direction}-${item.amountCents}-${item.categoryName}-${item.accountName}-${item.note}-${item.occurredDate}`)
        if (this.hasMore) {
          ListItem() {
            Text(this.loading ? '正在加载…' : '上滑加载更多')
              .fontSize(12)
              .fontColor('#B0B5BD')
              .width('100%')
              .padding({ top: 14, bottom: 24 })
              .textAlign(TextAlign.Center)
          }
        }
      }
      .layoutWeight(1)
      .width('100%')
      .backgroundColor(Color.White)
      .divider({ strokeWidth: 0 })
      .onReachEnd(() => {
        this.loadMore();
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}

