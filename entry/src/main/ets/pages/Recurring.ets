import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { DBManager, RecurringRow } from '../data/DBManager';
import { AccountRow, CategoryRow } from '../data/Models';

/**
 * 周期账单：房租、话费、订阅这类每月固定的一笔。
 * 到日子自己在首页提醒，确认后才生成流水，不会背着你记账。
 */
@Entry
@Component
struct RecurringPage {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State items: RecurringRow[] = [];
  @State cats: CategoryRow[] = [];
  @State accs: AccountRow[] = [];
  @State catOptions: SelectOption[] = [];
  @State accOptions: SelectOption[] = [];
  @State expanded: number = 0;
  @State showForm: boolean = false;
  @State editId: number = 0;
  @State formName: string = '';
  @State formAmount: string = '';
  @State formDay: string = '1';
  @State formNote: string = '';
  @State formCatIndex: number = 0;
  @State formAccIndex: number = 0;
  @State topInset: number = 0;
  @State loading: boolean = true;

  aboutToAppear(): void {
    this.measureSafeArea();
  }

  onPageShow(): void {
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

  period(): string {
    const d = new Date();
    return `${d.getFullYear()}-${(d.getMonth() + 1).toString().padStart(2, '0')}`;
  }

  async load(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    this.items = await DBManager.listRecurring();
    const allCats = await DBManager.listCategories();
    const ec: CategoryRow[] = [];
    const opts: SelectOption[] = [];
    for (let i = 0; i < allCats.length; i++) {
      if (allCats[i].kind === 'expense') {
        ec.push(allCats[i]);
        opts.push({ value: allCats[i].name });
      }
    }
    this.cats = ec;
    this.catOptions = opts;
    this.accs = await DBManager.listAccounts();
    const aopts: SelectOption[] = [];
    for (let i = 0; i < this.accs.length; i++) {
      aopts.push({ value: this.accs[i].name });
    }
    this.accOptions = aopts;
    this.loading = false;
  }

  money(cents: number): string {
    if (this.hideAmount) {
      return '***';
    }
    const yuan = Math.floor(cents / 100);
    const fen = (cents % 100).toString().padStart(2, '0');
    return `¥${yuan}.${fen}`;
  }

  isDone(r: RecurringRow): boolean {
    return r.lastPeriod === this.period();
  }

  resetForm(): void {
    this.editId = 0;
    this.formName = '';
    this.formAmount = '';
    this.formDay = '1';
    this.formNote = '';
    this.formCatIndex = 0;
    this.formAccIndex = 0;
  }

  openAdd(): void {
    this.resetForm();
    this.expanded = 0;
    this.showForm = true;
  }

  openEdit(r: RecurringRow): void {
    this.editId = r.id;
    this.formName = r.name;
    this.formAmount = (r.amountCents / 100).toString();
    this.formDay = r.dayOfMonth.toString();
    this.formNote = r.note;
    this.formCatIndex = 0;
    for (let i = 0; i < this.cats.length; i++) {
      if (this.cats[i].id === r.categoryId) {
        this.formCatIndex = i;
      }
    }
    this.formAccIndex = 0;
    for (let i = 0; i < this.accs.length; i++) {
      if (this.accs[i].id === r.accountId) {
        this.formAccIndex = i;
      }
    }
    this.expanded = 0;
    this.showForm = true;
  }

  async save(): Promise<void> {
    const yuan = Number.parseFloat(this.formAmount.trim());
    if (!(yuan > 0)) {
      this.getUIContext().getPromptAction().showToast({ message: '金额写个大于 0 的数' });
      return;
    }
    const cents = Math.round(yuan * 100);
    const day = Number.parseInt(this.formDay.trim());
    if (!(day >= 1 && day <= 31)) {
      this.getUIContext().getPromptAction().showToast({ message: '日期写 1 到 31 之间的数字' });
      return;
    }
    const catId = this.cats.length > 0 && this.formCatIndex < this.cats.length ?
      this.cats[this.formCatIndex].id : 0;
    const accId = this.accs.length > 0 && this.formAccIndex < this.accs.length ?
      this.accs[this.formAccIndex].id : 0;
    try {
      if (this.editId > 0) {
        await DBManager.updateRecurring(this.editId, this.formName, 'OUT', cents,
          catId, accId, day, this.formNote);
      } else {
        await DBManager.addRecurring(this.formName, 'OUT', cents, catId, accId, day, this.formNote);
      }
      this.showForm = false;
      this.resetForm();
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: '存好了' });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `保存失败：${e.message}` });
    }
  }

  async runNow(r: RecurringRow): Promise<void> {
    const n = await DBManager.runRecurring([r], this.period());
    await this.load();
    this.getUIContext().getPromptAction().showToast({
      message: n > 0 ? `已生成 ${this.money(r.amountCents)} 到 ${r.name}` : '本月已经生成过了'
    });
  }

  async toggle(r: RecurringRow): Promise<void> {
    await DBManager.setRecurringEnabled(r.id, r.enabled === 1 ? 0 : 1);
    await this.load();
  }

  async remove(r: RecurringRow): Promise<void> {
    const res = await this.getUIContext().getPromptAction().showDialog({
      title: '删掉这一项？',
      message: `「${r.name}」以后不再每月提醒。已经生成过的流水不会动。`,
      buttons: [
        { text: '取消', color: '#6B7280' },
        { text: '删掉', color: '#E5484D' }
      ]
    });
    if (res.index === 1) {
      await DBManager.deleteRecurring(r.id);
      await this.load();
    }
  }

  @Builder
  itemRow(r: RecurringRow) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(r.name)
              .fontSize(15)
              .fontColor(r.enabled === 1 ? '#1F2937' : '#9CA3AF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (r.enabled !== 1) {
              Text('已停用')
                .fontSize(10)
                .fontColor('#8C8C8C')
                .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                .borderRadius(6)
                .backgroundColor('#F0F1F3')
            }
          }
          Text(`每月 ${r.dayOfMonth} 号 · ${r.categoryName === '' ? '未设分类' : r.categoryName} · ${r.accountName === '' ? '未设账户' : r.accountName}`)
            .fontSize(11)
            .fontColor('#9CA3AF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Column({ space: 3 }) {
          Text(`-${this.money(r.amountCents)}`)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(r.enabled === 1 ? '#E5484D' : '#B0B5BD')
          Text(this.isDone(r) ? '本月已生成' : '本月待生成')
            .fontSize(10)
            .fontColor(this.isDone(r) ? '#12A150' : '#E5A100')
        }
        .alignItems(HorizontalAlign.End)
      }
      .width('100%')

      if (this.expanded === r.id) {
        Row({ space: 8 }) {
          if (!this.isDone(r) && r.enabled === 1) {
            Button('生成本月')
              .height(30)
              .fontSize(12)
              .backgroundColor('#2563EB')
              .fontColor(Color.White)
              .onClick(() => {
                this.runNow(r);
              })
          }
          Button('编辑')
            .height(30)
            .fontSize(12)
            .backgroundColor('#EEF2FF')
            .fontColor('#2563EB')
            .onClick(() => {
              this.openEdit(r);
            })
          Button(r.enabled === 1 ? '停用' : '启用')
            .height(30)
            .fontSize(12)
            .backgroundColor('#EDEEF0')
            .fontColor('#4B5563')
            .onClick(() => {
              this.toggle(r);
            })
          Button('删除')
            .height(30)
            .fontSize(12)
            .backgroundColor('#FDECEC')
            .fontColor('#E5484D')
            .onClick(() => {
              this.remove(r);
            })
        }
        .width('100%')
        .padding({ top: 2 })
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .onClick(() => {
      this.expanded = this.expanded === r.id ? 0 : r.id;
    })
  }

  @Builder
  formCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.editId > 0 ? '改这一项' : '加一项固定支出')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#1F2937')
          .layoutWeight(1)
        Text('取消')
          .fontSize(12)
          .fontColor('#6B7280')
          .onClick(() => {
            this.showForm = false;
            this.resetForm();
          })
      }
      .width('100%')

      TextInput({ text: this.formName, placeholder: '名称，比如「房租」「话费」' })
        .height(40)
        .backgroundColor('#F3F4F6')
        .onChange((v: string) => {
          this.formName = v;
        })

      Row({ space: 8 }) {
        TextInput({ text: this.formAmount, placeholder: '金额（元）' })
          .height(40)
          .type(InputType.Number)
          .backgroundColor('#F3F4F6')
          .layoutWeight(1)
          .onChange((v: string) => {
            this.formAmount = v;
          })
        TextInput({ text: this.formDay, placeholder: '每月几号' })
          .height(40)
          .width(110)
          .type(InputType.Number)
          .backgroundColor('#F3F4F6')
          .onChange((v: string) => {
            this.formDay = v;
          })
      }
      .width('100%')

      Row({ space: 8 }) {
        Select(this.catOptions.length > 0 ? this.catOptions : [{ value: '未设分类' }])
          .height(40)
          .selected(this.formCatIndex)
          .value(this.cats.length > 0 && this.formCatIndex < this.cats.length ?
            this.cats[this.formCatIndex].name : '未设分类')
          .backgroundColor('#F3F4F6')
          .layoutWeight(1)
          .onSelect((index: number) => {
            this.formCatIndex = index;
          })
        Select(this.accOptions.length > 0 ? this.accOptions : [{ value: '未设账户' }])
          .height(40)
          .selected(this.formAccIndex)
          .value(this.accs.length > 0 && this.formAccIndex < this.accs.length ?
            this.accs[this.formAccIndex].name : '未设账户')
          .backgroundColor('#F3F4F6')
          .layoutWeight(1)
          .onSelect((index: number) => {
            this.formAccIndex = index;
          })
      }
      .width('100%')

      TextInput({ text: this.formNote, placeholder: '备注（可空，会写进生成的流水）' })
        .height(40)
        .backgroundColor('#F3F4F6')
        .onChange((v: string) => {
          this.formNote = v;
        })

      Button('保存')
        .width('100%')
        .height(44)
        .backgroundColor('#2563EB')
        .fontColor(Color.White)
        .onClick(() => {
          this.save();
        })
    }
    .width('100%')
    .padding(14)
    .borderRadius(16)
    .backgroundColor(Color.White)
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
        Text('周期账单')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('    ').fontSize(15)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 + this.topInset, bottom: 10 })

      Scroll() {
        Column({ space: 10 }) {
          Text('房租、话费、会员订阅这种每月固定的一笔。到日子在首页提醒，你点确认才生成流水，不会背着你记账。')
            .fontSize(12)
            .fontColor('#6B7280')
            .width('100%')
            .padding(14)
            .borderRadius(12)
            .backgroundColor(Color.White)

          if (this.showForm) {
            this.formCard()
          } else {
            Button('+ 添加一项固定支出')
              .width('100%')
              .height(44)
              .backgroundColor('#EEF2FF')
              .fontColor('#2563EB')
              .fontSize(14)
              .onClick(() => {
                this.openAdd();
              })
          }

          Column({ space: 0 }) {
            Text('已有的')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#1F2937')
              .width('100%')
              .padding({ bottom: 2 })
            Text('点一行可以生成本月、编辑、停用或删掉。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
              .padding({ bottom: 4 })
            if (this.loading) {
              Text('读取中…').fontSize(12).fontColor('#9CA3AF').padding({ top: 12, bottom: 12 })
            } else if (this.items.length === 0) {
              Text('还没有加过。上面加一项，下个月就不用记着去补了。')
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width('100%')
                .padding({ top: 12, bottom: 12 })
            } else {
              ForEach(this.items, (r: RecurringRow) => {
                Column() {
                  this.itemRow(r)
                  Divider().color('#F0F1F3')
                }
                .width('100%')
              }, (r: RecurringRow) => `${r.id}-${r.enabled}-${r.lastPeriod}-${this.expanded}`)
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(16)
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
