import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { DBManager, BudgetOverview, CategoryBudget, YearBudgetOverview } from '../data/DBManager';

/**
 * 分类预算页：一个月度总上限 + 每个支出分类各自的额度，长期沿用、随时改。
 * 80% 变黄、100% 变红。
 */
@Entry
@Component
struct BudgetPage {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State totalLimit: number = 0;
  @State totalSpent: number = 0;
  @State uncategorized: number = 0;
  @State items: CategoryBudget[] = [];
  @State periodLabel: string = '';
  @State lastPeriodLabel: string = '';
  @State curPeriod: string = '';
  // 全年预算
  @State yearLabel: string = '';
  @State yearKey: string = '';
  @State yearLimit: number = 0;
  @State yearSpent: number = 0;
  @State yearItems: CategoryBudget[] = [];
  // 分类额度排序：usage=用量优先（默认），limit=额度大优先，spent=已花多优先，name=按名称
  @State sortBy: string = 'usage';
  @State editKey: number = -999;
  @State editText: string = '';
  @State editHint: string = '';
  @State topInset: number = 0;
  // 进度条显示方式：fill=随花费增长，battery=像电量一样递减
  @State barStyle: string = 'fill';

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
    const now = new Date();
    const p = (n: number): string => n.toString().padStart(2, '0');
    const period = `${now.getFullYear()}-${p(now.getMonth() + 1)}`;
    this.curPeriod = period;
    const last = new Date(now.getFullYear(), now.getMonth() - 1, 1);
    const lastPeriod = `${last.getFullYear()}-${p(last.getMonth() + 1)}`;
    this.periodLabel = `${now.getFullYear()} 年 ${now.getMonth() + 1} 月`;
    this.lastPeriodLabel = `${last.getMonth() + 1} 月`;

    // 进到新月份时先留一份当月额度快照，以后查历史才是当时的值
    await DBManager.ensureMonthSnapshot(period);

    const ov: BudgetOverview = await DBManager.budgetOverview(period, lastPeriod);
    this.totalLimit = ov.totalLimitCents;
    this.totalSpent = ov.totalSpentCents;
    this.uncategorized = ov.uncategorizedCents;

    const style = await DBManager.getPref('budget_bar_style');
    if (style === 'battery' || style === 'fill') {
      this.barStyle = style;
    }

    const list: CategoryBudget[] = [];
    for (let i = 0; i < ov.items.length; i++) {
      const it = ov.items[i];
      if (it.limitCents > 0 || it.spentCents > 0) {
        list.push(it);
      }
    }
    // 没花也没设的分类也留下来，方便直接设额度（排在最后）
    for (let i = 0; i < ov.items.length; i++) {
      const it = ov.items[i];
      if (it.limitCents === 0 && it.spentCents === 0) {
        list.push(it);
      }
    }
    const sortKey = await DBManager.getPref('budget_sort');
    if (sortKey === 'usage' || sortKey === 'limit' || sortKey === 'spent' || sortKey === 'name') {
      this.sortBy = sortKey;
    }
    this.items = this.sortList(list);

    // 全年
    const yr = `${now.getFullYear()}`;
    this.yearKey = yr;
    this.yearLabel = `${now.getFullYear()} 年`;
    const yov: YearBudgetOverview = await DBManager.yearOverview(yr);
    this.yearLimit = yov.totalLimitCents;
    this.yearSpent = yov.totalSpentCents;
    const yl: CategoryBudget[] = [];
    for (let i = 0; i < yov.items.length; i++) {
      const it = yov.items[i];
      if (it.limitCents > 0 || it.spentCents > 0) {
        yl.push(it);
      }
    }
    yl.sort((a: CategoryBudget, b: CategoryBudget) => {
      const ra = a.limitCents > 0 ? a.spentCents / a.limitCents : 0;
      const rb = b.limitCents > 0 ? b.spentCents / b.limitCents : 0;
      if (ra !== rb) {
        return rb - ra;
      }
      return b.spentCents - a.spentCents;
    });
    this.yearItems = this.sortList(yl);
  }

  /** 分类额度排序：usage=用得多/超得多优先，limit=额度大优先，spent=已花多优先，name=按分类名 */
  sortList(list: CategoryBudget[]): CategoryBudget[] {
    const out: CategoryBudget[] = list.slice();
    if (this.sortBy === 'limit') {
      out.sort((a: CategoryBudget, b: CategoryBudget) => {
        if (a.limitCents !== b.limitCents) {
          return b.limitCents - a.limitCents;
        }
        return b.spentCents - a.spentCents;
      });
    } else if (this.sortBy === 'spent') {
      out.sort((a: CategoryBudget, b: CategoryBudget) => {
        if (a.spentCents !== b.spentCents) {
          return b.spentCents - a.spentCents;
        }
        return b.limitCents - a.limitCents;
      });
    } else if (this.sortBy === 'name') {
      out.sort((a: CategoryBudget, b: CategoryBudget) => a.name.localeCompare(b.name, 'zh'));
    } else {
      out.sort((a: CategoryBudget, b: CategoryBudget) => {
        const ra = a.limitCents > 0 ? a.spentCents / a.limitCents : 0;
        const rb = b.limitCents > 0 ? b.spentCents / b.limitCents : 0;
        if (ra !== rb) {
          return rb - ra;
        }
        return b.spentCents - a.spentCents;
      });
    }
    return out;
  }

  async setSort(key: string): Promise<void> {
    if (this.sortBy === key) {
      return;
    }
    this.sortBy = key;
    DBManager.setPref('budget_sort', key);
    await this.load();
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

  ratio(spent: number, limit: number): number {
    if (limit <= 0) {
      return 0;
    }
    return spent / limit;
  }

  isBattery(): boolean {
    return this.barStyle === 'battery';
  }

  /** 条子实际填充的量：增长模式填"已花"，电量模式填"剩余" */
  barCents(spent: number, limit: number): number {
    if (limit <= 0) {
      return 0;
    }
    if (this.isBattery()) {
      return limit - spent > 0 ? limit - spent : 0;
    }
    return spent;
  }

  barColor(spent: number, limit: number): string {
    if (limit <= 0) {
      return '#D6DAE0';
    }
    if (spent > limit) {
      return '#E5484D';
    }
    if (this.isBattery()) {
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

  barPercent(spent: number, limit: number): string {
    if (limit <= 0) {
      return '0%';
    }
    const v = Math.min(this.barCents(spent, limit) / limit * 100, 100);
    return `${v.toFixed(1)}%`;
  }

  openEditor(key: number, current: number, hint: string): void {
    this.editKey = key;
    this.editText = current > 0 ? (current / 100).toFixed(2) : '';
    this.editHint = hint;
  }

  async saveBudget(key: number): Promise<void> {
    const v = Number.parseFloat(this.editText);
    if (this.editText !== '' && (Number.isNaN(v) || v < 0)) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入正确的金额' });
      return;
    }
    const cents = this.editText === '' ? 0 : Math.round(v * 100);
    try {
      await DBManager.setBudget(key, cents, this.curPeriod);
      this.editKey = -999;
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: cents === 0 ? '已取消该额度' : '额度已保存' });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `保存失败: ${e.message}` });
    }
  }

  async saveYearBudget(categoryId: number): Promise<void> {
    const v = Number.parseFloat(this.editText);
    if (this.editText !== '' && (Number.isNaN(v) || v < 0)) {
      this.getUIContext().getPromptAction().showToast({ message: '请输入正确的金额' });
      return;
    }
    const cents = this.editText === '' ? 0 : Math.round(v * 100);
    try {
      await DBManager.setYearLimit(this.yearKey, categoryId, cents);
      this.editKey = -999;
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: cents === 0 ? '已取消该年度额度' : '年度额度已保存' });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `保存失败: ${e.message}` });
    }
  }

  @Builder
  sortRow() {
    Row({ space: 6 }) {
      Text('排序').fontSize(12).fontColor('#6B7280')
      this.sortChip('usage', '用量')
      this.sortChip('limit', '额度')
      this.sortChip('spent', '已花')
      this.sortChip('name', '名称')
    }
    .width('100%')
  }

  @Builder
  sortChip(key: string, label: string) {
    Text(label)
      .fontSize(12)
      .fontColor(this.sortBy === key ? '#FFFFFF' : '#4B5563')
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(14)
      .backgroundColor(this.sortBy === key ? '#2563EB' : '#EDEEF0')
      .onClick(() => {
        this.setSort(key);
      })
  }

  @Builder
  progressBar(spent: number, limit: number) {
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width('100%')
        .height(6)
        .borderRadius(3)
        .backgroundColor(spent > limit ? '#FDECEE' : '#F0F1F3')
      if (limit > 0) {
        Row()
          .width(this.barPercent(spent, limit))
          .height(6)
          .borderRadius(3)
          .backgroundColor(this.barColor(spent, limit))
      }
    }
    .width('100%')
    .height(6)
  }

  @Builder
  totalCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(`${this.periodLabel} · 月度预算`).fontSize(13).fontColor('#8C8C8C').layoutWeight(1)
        Button(this.editKey === 0 ? '收起' : '改总额')
          .type(ButtonType.Normal)
          .fontSize(12)
          .fontColor('#2563EB')
          .backgroundColor(Color.Transparent)
          .height(30)
          .padding({ left: 8, right: 8 })
          .onClick(() => {
            if (this.editKey === 0) {
              this.editKey = -999;
            } else {
              this.openEditor(0, this.totalLimit, '本月总支出上限（元）');
            }
          })
      }
      .width('100%')

      if (this.editKey === 0) {
        Row({ space: 8 }) {
          TextInput({ text: this.editText, placeholder: this.editHint })
            .type(InputType.NUMBER_DECIMAL)
            .height(40)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.editText = v;
            })
          Button('保存')
            .height(40)
            .fontSize(13)
            .onClick(() => {
              this.saveBudget(0);
            })
          Button('取消')
            .height(40)
            .fontSize(13)
            .backgroundColor('#EDEEF0')
            .fontColor('#4B5563')
            .onClick(() => {
              this.editKey = -999;
            })
        }
        .width('100%')
      } else if (this.totalLimit > 0) {
        Row({ space: 4 }) {
          Text(this.isBattery() ?
            this.money(this.totalLimit - this.totalSpent > 0 ? this.totalLimit - this.totalSpent : 0) :
            this.money(this.totalSpent))
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.totalSpent > this.totalLimit ? '#E5484D' : '#1F2937')
          Text(`/ ${this.money(this.totalLimit)}`).fontSize(14).fontColor('#9CA3AF')
          Text(this.isBattery() ? '还能花' : '已花')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .layoutWeight(1)
            .textAlign(TextAlign.End)
        }
        .width('100%')

        this.progressBar(this.totalSpent, this.totalLimit)

        Row() {
          Text(`已用 ${(this.ratio(this.totalSpent, this.totalLimit) * 100).toFixed(1)}%`)
            .fontSize(12)
            .fontColor(this.barColor(this.totalSpent, this.totalLimit))
            .layoutWeight(1)
          if (this.totalSpent > this.totalLimit) {
            Text(`超支 ${this.money(this.totalSpent - this.totalLimit)}`)
              .fontSize(12)
              .fontColor('#E5484D')
          } else if (this.isBattery()) {
            Text(`已花 ${this.money(this.totalSpent)}`)
              .fontSize(12)
              .fontColor('#6B7280')
          } else {
            Text(`还能花 ${this.money(this.totalLimit - this.totalSpent)}`)
              .fontSize(12)
              .fontColor('#6B7280')
          }
        }
        .width('100%')
      } else {
        Text('还没设月度总上限。设一个，超了整月都会盯着你。')
          .fontSize(13)
          .fontColor('#9CA3AF')
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(Color.White)
  }

  /** 年度总额用 -1，分类年度额度用 -1000-id，和月度（0 / 正数）分开 */
  yearTotalKey(): number {
    return -1;
  }

  yearCatKey(categoryId: number): number {
    return -1000 - categoryId;
  }

  @Builder
  yearCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(`${this.yearLabel} · 全年预算`).fontSize(13).fontColor('#8C8C8C').layoutWeight(1)
        Button(this.editKey === -1 ? '收起' : '改总额')
          .type(ButtonType.Normal)
          .fontSize(12)
          .fontColor('#2563EB')
          .backgroundColor(Color.Transparent)
          .height(30)
          .padding({ left: 8, right: 8 })
          .onClick(() => {
            if (this.editKey === -1) {
              this.editKey = -999;
            } else {
              this.openEditor(-1, this.yearLimit, '今年总支出上限（元）');
            }
          })
      }
      .width('100%')

      if (this.editKey === -1) {
        Row({ space: 8 }) {
          TextInput({ text: this.editText, placeholder: this.editHint })
            .type(InputType.NUMBER_DECIMAL)
            .height(40)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.editText = v;
            })
          Button('保存')
            .height(40)
            .fontSize(13)
            .onClick(() => {
              this.saveYearBudget(0);
            })
          Button('取消')
            .height(40)
            .fontSize(13)
            .backgroundColor('#EDEEF0')
            .fontColor('#4B5563')
            .onClick(() => {
              this.editKey = -999;
            })
        }
        .width('100%')
      } else if (this.yearLimit > 0) {
        Row({ space: 4 }) {
          Text(this.isBattery() ?
            this.money(this.yearLimit - this.yearSpent > 0 ? this.yearLimit - this.yearSpent : 0) :
            this.money(this.yearSpent))
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.yearSpent > this.yearLimit ? '#E5484D' : '#1F2937')
          Text(`/ ${this.money(this.yearLimit)}`).fontSize(14).fontColor('#9CA3AF')
          Text(this.isBattery() ? '还能花' : '今年已花')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .layoutWeight(1)
            .textAlign(TextAlign.End)
        }
        .width('100%')

        this.progressBar(this.yearSpent, this.yearLimit)

        Row() {
          Text(`已用 ${(this.ratio(this.yearSpent, this.yearLimit) * 100).toFixed(1)}%`)
            .fontSize(12)
            .fontColor(this.barColor(this.yearSpent, this.yearLimit))
            .layoutWeight(1)
          if (this.yearSpent > this.yearLimit) {
            Text(`超支 ${this.money(this.yearSpent - this.yearLimit)}`)
              .fontSize(12)
              .fontColor('#E5484D')
          } else {
            Text(`还能花 ${this.money(this.yearLimit - this.yearSpent)}`)
              .fontSize(12)
              .fontColor('#6B7280')
          }
        }
        .width('100%')
      } else {
        Text(`今年还没设总上限。设一个，全年超了也能提前看出来。`)
          .fontSize(13)
          .fontColor('#9CA3AF')
          .width('100%')
      }

      if (this.yearItems.length > 0) {
        Divider().color('#F0F1F3')
        Text('分类年度额度（点一行改，留空保存表示取消）')
          .fontSize(11)
          .fontColor('#9CA3AF')
          .width('100%')
        ForEach(this.yearItems, (item: CategoryBudget) => {
          Column({ space: 6 }) {
            if (this.editKey === this.yearCatKey(item.categoryId)) {
              Row({ space: 8 }) {
                Text(item.name).fontSize(14).fontColor('#1F2937').width(80)
                TextInput({ text: this.editText, placeholder: this.editHint })
                  .type(InputType.NUMBER_DECIMAL)
                  .height(38)
                  .layoutWeight(1)
                  .onChange((v: string) => {
                    this.editText = v;
                  })
                Button('保存')
                  .height(38)
                  .fontSize(12)
                  .onClick(() => {
                    this.saveYearBudget(item.categoryId);
                  })
                Button('取消')
                  .height(38)
                  .fontSize(12)
                  .backgroundColor('#EDEEF0')
                  .fontColor('#4B5563')
                  .onClick(() => {
                    this.editKey = -999;
                  })
              }
              .width('100%')
            } else {
              Row({ space: 8 }) {
                Column({ space: 2 }) {
                  Text(item.name).fontSize(14).fontColor('#1F2937')
                  Text(item.limitCents > 0 ? '年度额度' : '未设年度额度')
                    .fontSize(11)
                    .fontColor('#B0B5BD')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                if (item.limitCents > 0) {
                  Column({ space: 2 }) {
                    Text(`${this.money(item.spentCents)} / ${this.money(item.limitCents)}`)
                      .fontSize(13)
                      .fontColor(this.barColor(item.spentCents, item.limitCents))
                    Text(item.spentCents > item.limitCents ?
                      `超 ${this.money(item.spentCents - item.limitCents)}` :
                      `剩 ${this.money(item.limitCents - item.spentCents)}`)
                      .fontSize(11)
                      .fontColor(item.spentCents > item.limitCents ? '#E5484D' : '#9CA3AF')
                  }
                  .alignItems(HorizontalAlign.End)
                } else {
                  Text(`已花 ${this.money(item.spentCents)}`)
                    .fontSize(12)
                    .fontColor('#9CA3AF')
                }
              }
              .width('100%')

              if (item.limitCents > 0) {
                this.progressBar(item.spentCents, item.limitCents)
              }
            }
          }
          .width('100%')
          .padding({ top: 8, bottom: 8 })
          .onClick(() => {
            if (this.editKey === this.yearCatKey(item.categoryId)) {
              this.editKey = -999;
            } else {
              this.openEditor(this.yearCatKey(item.categoryId), item.limitCents, '这个分类的年度额度（元）');
            }
          })
        }, (item: CategoryBudget) => `y-${item.categoryId}-${item.limitCents}-${item.spentCents}-${this.editKey}`)
      } else {
        Divider().color('#F0F1F3')
        Text('分类年度额度都还没设。想在全年层面管住某一类，点下面各分类先设个月度额度即可，年度额度随后可补。')
          .fontSize(11)
          .fontColor('#9CA3AF')
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(Color.White)
  }

  @Builder
  categoryRow(item: CategoryBudget) {    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(item.name).fontSize(14).fontColor('#1F2937')
          Text(`上月 ${this.money(item.lastSpentCents)}`)
            .fontSize(11)
            .fontColor('#B0B5BD')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (item.limitCents > 0) {
          Column({ space: 2 }) {
            Text(this.isBattery() ?
              `还能 ${this.money(item.limitCents - item.spentCents > 0 ? item.limitCents - item.spentCents : 0)}` :
              `${this.money(item.spentCents)} / ${this.money(item.limitCents)}`)
              .fontSize(13)
              .fontColor(this.barColor(item.spentCents, item.limitCents))
            Text(this.isBattery() ?
              `已花 ${this.money(item.spentCents)}${item.spentCents > item.limitCents ? '（超了）' : ''}` :
              (item.spentCents > item.limitCents ?
                `超 ${this.money(item.spentCents - item.limitCents)}` : `剩 ${this.money(item.limitCents - item.spentCents)}`))
              .fontSize(11)
              .fontColor(item.spentCents > item.limitCents ? '#E5484D' : '#9CA3AF')
          }
          .alignItems(HorizontalAlign.End)
        } else {
          Text(`已花 ${this.money(item.spentCents)}`)
            .fontSize(12)
            .fontColor('#9CA3AF')
        }
      }
      .width('100%')

      if (item.limitCents > 0) {
        this.progressBar(item.spentCents, item.limitCents)
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .onClick(() => {
      if (this.editKey === item.categoryId) {
        this.editKey = -999;
      } else {
        this.openEditor(item.categoryId, item.limitCents,
          item.lastSpentCents > 0 ? `建议参考上月 ${this.money(item.lastSpentCents)}` : '这个分类的月度额度（元）');
      }
    })
  }

  @Builder
  categoryEditor(item: CategoryBudget) {
    Row({ space: 8 }) {
      TextInput({ text: this.editText, placeholder: this.editHint })
        .type(InputType.NUMBER_DECIMAL)
        .height(40)
        .layoutWeight(1)
        .onChange((v: string) => {
          this.editText = v;
        })
      Button('保存')
        .height(40)
        .fontSize(13)
        .onClick(() => {
          this.saveBudget(item.categoryId);
        })
      Button('取消')
        .height(40)
        .fontSize(13)
        .backgroundColor('#EDEEF0')
        .fontColor('#4B5563')
        .onClick(() => {
          this.editKey = -999;
        })
    }
    .width('100%')
    .padding({ bottom: 10 })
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
        Text('分类预算')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Button('历史 ›')
          .type(ButtonType.Normal)
          .fontSize(13)
          .fontColor('#2563EB')
          .backgroundColor(Color.Transparent)
          .height(30)
          .padding({ left: 6, right: 6 })
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/BudgetHistory' });
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 + this.topInset, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          Row({ space: 8 }) {
            Text('进度条').fontSize(12).fontColor('#6B7280')
            Text('正计')
              .fontSize(12)
              .fontColor(this.barStyle === 'fill' ? '#FFFFFF' : '#4B5563')
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.barStyle === 'fill' ? '#2563EB' : '#EDEEF0')
              .onClick(() => {
                this.barStyle = 'fill';
                DBManager.setPref('budget_bar_style', 'fill');
              })
            Text('倒计')
              .fontSize(12)
              .fontColor(this.barStyle === 'battery' ? '#FFFFFF' : '#4B5563')
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.barStyle === 'battery' ? '#12A150' : '#EDEEF0')
              .onClick(() => {
                this.barStyle = 'battery';
                DBManager.setPref('budget_bar_style', 'battery');
              })
          }
          .width('100%')

          this.sortRow()

          this.totalCard()

          Column() {
            Text('各分类额度')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .width('100%')
              .padding({ bottom: 4 })
            Text('点一行就能设额度，留空保存表示取消。额度会一直沿用，不限某一个月。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding({ bottom: 6 })

            ForEach(this.items, (item: CategoryBudget) => {
              Column() {
                if (this.editKey === item.categoryId) {
                  this.categoryEditor(item)
                } else {
                  this.categoryRow(item)
                }
                Divider().color('#F0F1F3')
              }
              .width('100%')
            }, (item: CategoryBudget) => `${item.categoryId}-${item.limitCents}-${item.spentCents}-${this.editKey}`)
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          this.yearCard()

          if (this.uncategorized > 0) {
            Text(`还有 ${this.money(this.uncategorized)} 待归类，归好类后会自动算进对应分类。`)
              .fontSize(12)
              .fontColor('#B26B00')
              .width('100%')
              .padding(12)
              .borderRadius(12)
              .backgroundColor('#FFF6E6')
          }

          Text('说明：预算按自然月统计支出（转给他人也算支出），收入不进预算；抵扣型红包和立减券本就不算支出，不影响额度。')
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
