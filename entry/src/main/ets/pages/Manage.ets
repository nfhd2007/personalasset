import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { AccountStat, AccTypeRow, CategoryStat } from '../data/Models';
import { DBManager } from '../data/DBManager';

/** 类型换色时的预设色板 */
const TYPE_COLORS: string[] = ['#2563EB', '#12A150', '#E5A100', '#7C3AED', '#0EA5E9',
  '#F59E0B', '#E5484D', '#6B7280', '#059669', '#E11D48'];

/**
 * 账户与分类的自定义：新增 / 改名 / 删除。
 * 删除守住两条线：账户有流水或余额不为 0 不让删，分类有流水不让删。
 * 账户类型也在这里管理：内置 6 种只读，自定义类型可改名、换色、删除。
 */
@Entry
@Component
struct Manage {
  @StorageLink('hideAmount') hideAmount: boolean = true;
  @State tab: number = 0;
  @State accounts: AccountStat[] = [];
  @State cats: CategoryStat[] = [];
  @State types: AccTypeRow[] = [];
  @State topInset: number = 0;

  @State editAccId: number = 0;
  @State accNameText: string = '';
  @State addingAcc: boolean = false;
  @State newAccName: string = '';
  @State newAccType: string = 'bank';
  @State newAccBalance: string = '';

  /** 正在改类型的账户 id（展开该行的类型 chips） */
  @State typeEditAccId: number = 0;

  /** 类型管理：改名 / 换色 / 新增 */
  @State editTypeId: number = 0;
  @State typeNameText: string = '';
  @State typeColorText: string = '#2563EB';
  @State addingType: boolean = false;
  @State newTypeName: string = '';
  @State newTypeColor: string = '#2563EB';
  @State newTypeLiab: number = 0;
  @State newTypeIncNet: number = 1;

  @State editCatId: number = 0;
  @State catNameText: string = '';
  @State addingCat: boolean = false;
  @State newCatName: string = '';
  @State newCatKind: string = 'expense';

  @State busy: boolean = false;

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
    this.accounts = await DBManager.accountStats();
    this.cats = await DBManager.categoryStats();
    this.types = await DBManager.listAccountTypes();
  }

  /** 账户类型的中文名：查类型表，查不到就用 code 兜底 */
  typeNameOf(code: string): string {
    for (let i = 0; i < this.types.length; i++) {
      if (this.types[i].code === code) {
        return this.types[i].name;
      }
    }
    return code === '' ? '其他' : code;
  }

  typeColorOf(code: string): string {
    for (let i = 0; i < this.types.length; i++) {
      if (this.types[i].code === code) {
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
    const v = Math.abs(cents);
    return `${sign}¥${(v / 100).toFixed(2)}`;
  }

  /** "12.34" → 1234，空串按 0 */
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

  /** 账户类型选择条：内置 + 自定义，横向可滚，类型多了也不会挤 */
  @Builder
  accTypeRow() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.types, (t: AccTypeRow) => {
          Text(t.name)
            .fontSize(13)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(this.newAccType === t.code ? '#2563EB' : '#F2F3F5')
            .fontColor(this.newAccType === t.code ? Color.White : '#4B5563')
            .onClick(() => {
              this.newAccType = t.code;
            })
        }, (t: AccTypeRow) => `t_${t.id}-${t.name}-${t.color}`)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  /** 改已有账户的类型：选中即保存，负债属性跟着类型走 */
  @Builder
  accTypePicker(code: string) {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.types, (t: AccTypeRow) => {
          Text(t.name)
            .fontSize(13)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor(code === t.code ? '#2563EB' : '#F2F3F5')
            .fontColor(code === t.code ? Color.White : '#4B5563')
            .onClick(() => {
              this.changeAccType(t.code);
            })
        }, (t: AccTypeRow) => `at_${t.id}-${t.name}-${code === t.code}`)
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  /** 分类类型选择条 */
  @Builder
  catKindRow() {
    Row({ space: 6 }) {
      Text('支出')
        .fontSize(13)
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(this.newCatKind === 'expense' ? '#2563EB' : '#F2F3F5')
        .fontColor(this.newCatKind === 'expense' ? Color.White : '#4B5563')
        .onClick(() => {
          this.newCatKind = 'expense';
        })
      Text('收入')
        .fontSize(13)
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(this.newCatKind === 'income' ? '#2563EB' : '#F2F3F5')
        .fontColor(this.newCatKind === 'income' ? Color.White : '#4B5563')
        .onClick(() => {
          this.newCatKind = 'income';
        })
      Text('不计收支')
        .fontSize(13)
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(14)
        .backgroundColor(this.newCatKind === 'excluded' ? '#2563EB' : '#F2F3F5')
        .fontColor(this.newCatKind === 'excluded' ? Color.White : '#4B5563')
        .onClick(() => {
          this.newCatKind = 'excluded';
        })
    }
    .width('100%')
  }

  async saveAccName(id: number): Promise<void> {
    const name = this.accNameText.trim();
    if (name === '') {
      this.toast('账户名不能空着');
      return;
    }
    try {
      await DBManager.renameAccount(id, name);
      this.editAccId = 0;
      await this.reload();
      this.toast('已改名');
    } catch (e) {
      this.toast('改名失败：' + (e as Error).message);
    }
  }

  async saveNewAcc(): Promise<void> {
    const name = this.newAccName.trim();
    if (name === '') {
      this.toast('先填个账户名');
      return;
    }
    try {
      this.busy = true;
      await DBManager.addAccount(name, this.newAccType, this.yuanToCents(this.newAccBalance), 1);
      this.newAccName = '';
      this.newAccBalance = '';
      this.addingAcc = false;
      await this.reload();
      this.toast('账户已加好');
    } catch (e) {
      this.toast('新增失败：' + (e as Error).message);
    } finally {
      this.busy = false;
    }
  }

  /** 改某个账户的类型（负债属性跟着类型走） */
  async changeAccType(code: string): Promise<void> {
    const id = this.typeEditAccId;
    if (id <= 0) {
      return;
    }
    try {
      await DBManager.setAccountType(id, code);
      this.typeEditAccId = 0;
      await this.reload();
      this.toast(`已改成「${this.typeNameOf(code)}」`);
    } catch (e) {
      this.toast('改类型失败：' + (e as Error).message);
    }
  }

  /** 类型编辑保存：名字和颜色一起落库 */
  async saveTypeEdit(id: number): Promise<void> {
    const name = this.typeNameText.trim();
    if (name === '') {
      this.toast('类型名不能空着');
      return;
    }
    try {
      await DBManager.renameAccountType(id, name);
      await DBManager.setAccountTypeColor(id, this.typeColorText);
      this.editTypeId = 0;
      await this.reload();
      this.toast('已保存');
    } catch (e) {
      this.toast('保存失败：' + (e as Error).message);
    }
  }

  /** 类型换色 */
  async pickTypeColor(id: number, color: string): Promise<void> {
    try {
      await DBManager.setAccountTypeColor(id, color);
      await this.reload();
    } catch (e) {
      this.toast('换色失败：' + (e as Error).message);
    }
  }

  /** 新增自定义类型 */
  async saveNewType(): Promise<void> {
    const name = this.newTypeName.trim();
    if (name === '') {
      this.toast('先给类型起个名字');
      return;
    }
    for (let i = 0; i < this.types.length; i++) {
      if (this.types[i].name === name) {
        this.toast(`已经有「${name}」了`);
        return;
      }
    }
    try {
      this.busy = true;
      await DBManager.addAccountType(name, this.newTypeColor, this.newTypeLiab, this.newTypeIncNet);
      this.newTypeName = '';
      this.addingType = false;
      await this.reload();
      this.toast('类型已加好，新建账户时就能选');
    } catch (e) {
      this.toast('新增失败：' + (e as Error).message);
    } finally {
      this.busy = false;
    }
  }

  /** 删类型：内置不让删，有账户在用也不让删 */
  askDeleteType(t: AccTypeRow): void {
    if (t.isBuiltin === 1) {
      this.toast(`「${t.name}」是内置类型，不能删；想换名字直接改名`);
      return;
    }
    let used = 0;
    for (let i = 0; i < this.accounts.length; i++) {
      if (this.accounts[i].type === t.code) {
        used++;
      }
    }
    if (used > 0) {
      this.toast(`还有 ${used} 个账户在用「${t.name}」，先把它们改成别的类型再删`);
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '删除类型',
      message: `「${t.name}」下面没有账户，删掉不影响数据。`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#E5484D',
        action: () => {
          DBManager.deleteAccountType(t.id).then(() => {
            this.reload();
            this.toast('已删除');
          }).catch((e: Error) => {
            this.toast('删除失败：' + e.message);
          });
        }
      }
    });
  }

  askDeleteAcc(acc: AccountStat): void {
    this.getUIContext().showAlertDialog({
      title: '删除账户',
      message: `${acc.name}\n下面有 ${acc.txnCount} 笔流水，余额 ${this.money(acc.balanceCents)}。`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#E5484D',
        action: () => {
          this.doDeleteAcc(acc.id);
        }
      }
    });
  }

  async doDeleteAcc(id: number): Promise<void> {
    try {
      await DBManager.deleteAccount(id);
      await this.reload();
      this.toast('账户已删');
    } catch (e) {
      this.toast((e as Error).message);
    }
  }

  async saveCatName(id: number): Promise<void> {
    const name = this.catNameText.trim();
    if (name === '') {
      this.toast('分类名不能空着');
      return;
    }
    try {
      await DBManager.renameCategory(id, name);
      this.editCatId = 0;
      await this.reload();
      this.toast('已改名');
    } catch (e) {
      this.toast('改名失败：' + (e as Error).message);
    }
  }

  async saveNewCat(): Promise<void> {
    const name = this.newCatName.trim();
    if (name === '') {
      this.toast('先填个分类名');
      return;
    }
    try {
      this.busy = true;
      await DBManager.addCategory(name, this.newCatKind);
      this.newCatName = '';
      this.addingCat = false;
      await this.reload();
      this.toast('分类已加好');
    } catch (e) {
      this.toast('新增失败：' + (e as Error).message);
    } finally {
      this.busy = false;
    }
  }

  askDeleteCat(cat: CategoryStat): void {
    this.getUIContext().showAlertDialog({
      title: '删除分类',
      message: `${cat.name} 下面有 ${cat.txnCount} 笔流水。`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#E5484D',
        action: () => {
          this.doDeleteCat(cat.id);
        }
      }
    });
  }

  async doDeleteCat(id: number): Promise<void> {
    try {
      await DBManager.deleteCategory(id);
      await this.reload();
      this.toast('分类已删');
    } catch (e) {
      this.toast((e as Error).message);
    }
  }

  /** 账户上下移；已经是第一条/最后一条就提示 */
  async doMoveAcc(id: number, dir: number, can: boolean, word: string): Promise<void> {
    if (!can) {
      this.toast(`已经在最${word}面了`);
      return;
    }
    try {
      const ok = await DBManager.moveAccount(id, dir);
      if (ok) {
        await this.reload();
        this.toast('顺序已更新');
      }
    } catch (e) {
      this.toast('移动失败：' + (e as Error).message);
    }
  }

  /** 分类上下移 */
  async doMoveCat(id: number, dir: number, can: boolean, word: string): Promise<void> {
    if (!can) {
      this.toast(`已经在最${word}面了`);
      return;
    }
    try {
      const ok = await DBManager.moveCategory(id, dir);
      if (ok) {
        await this.reload();
        this.toast('顺序已更新');
      }
    } catch (e) {
      this.toast('移动失败：' + (e as Error).message);
    }
  }

  @Builder
  accountRow(a: AccountStat, index: number, total: number) {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(a.name)
            .fontSize(14)
            .fontColor('#1F2937')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            Text(`${this.typeNameOf(a.type)} · ${a.txnCount} 笔`)
              .fontSize(11)
              .fontColor('#2563EB')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .decoration({ type: TextDecorationType.Underline, color: '#2563EB' })
              .layoutWeight(1)
              .onClick(() => {
                this.editAccId = 0;
                this.editCatId = 0;
                if (this.typeEditAccId === a.id) {
                  this.typeEditAccId = 0;
                } else {
                  this.typeEditAccId = a.id;
                }
              })
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.money(a.balanceCents))
          .fontSize(14)
          .fontColor(a.isLiability === 1 ? '#E5484D' : '#1F2937')
        Text('↑')
          .fontSize(14)
          .fontColor(index > 0 ? '#2563EB' : '#D1D5DB')
          .padding({ left: 6, right: 4 })
          .onClick(() => {
            this.doMoveAcc(a.id, -1, index > 0, '上');
          })
        Text('↓')
          .fontSize(14)
          .fontColor(index < total - 1 ? '#2563EB' : '#D1D5DB')
          .padding({ left: 2, right: 4 })
          .onClick(() => {
            this.doMoveAcc(a.id, 1, index < total - 1, '下');
          })
        Text('改名')
          .fontSize(12)
          .fontColor('#2563EB')
          .padding({ left: 6, right: 6 })
          .onClick(() => {
            this.typeEditAccId = 0;
            this.editCatId = 0;
            if (this.editAccId === a.id) {
              this.editAccId = 0;
            } else {
              this.editAccId = a.id;
              this.accNameText = a.name;
            }
          })
        Text('删除')
          .fontSize(12)
          .fontColor('#E5484D')
          .padding({ left: 6, right: 6 })
          .onClick(() => {
            this.askDeleteAcc(a);
          })
      }
      .width('100%')
      .padding({ top: 11, bottom: 11 })

      if (this.typeEditAccId === a.id) {
        Column({ space: 6 }) {
          Text('把这个账户归到')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .width('100%')
          this.accTypePicker(a.type)
        }
        .width('100%')
        .padding({ bottom: 10 })
      }

      if (this.editAccId === a.id) {
        Row({ space: 8 }) {
          TextInput({ text: this.accNameText, placeholder: '账户名' })
            .height(40)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.accNameText = v;
            })
          Button('保存')
            .height(40)
            .fontSize(13)
            .onClick(() => {
              this.saveAccName(a.id);
            })
          Button('取消')
            .height(40)
            .fontSize(13)
            .backgroundColor('#F2F3F5')
            .fontColor('#4B5563')
            .onClick(() => {
              this.editAccId = 0;
            })
        }
        .width('100%')
        .padding({ bottom: 10 })
      }
    }
    .width('100%')
  }

  @Builder
  catRow(c: CategoryStat, index: number, total: number) {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(c.name)
            .fontSize(14)
            .fontColor('#1F2937')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${DBManager.categoryKindLabel(c.kind)} · ${c.txnCount} 笔`)
            .fontSize(11)
            .fontColor('#9CA3AF')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('↑')
          .fontSize(14)
          .fontColor(index > 0 ? '#2563EB' : '#D1D5DB')
          .padding({ left: 6, right: 4 })
          .onClick(() => {
            this.doMoveCat(c.id, -1, index > 0, '上');
          })
        Text('↓')
          .fontSize(14)
          .fontColor(index < total - 1 ? '#2563EB' : '#D1D5DB')
          .padding({ left: 2, right: 4 })
          .onClick(() => {
            this.doMoveCat(c.id, 1, index < total - 1, '下');
          })
        Text('改名')
          .fontSize(12)
          .fontColor('#2563EB')
          .padding({ left: 6, right: 6 })
          .onClick(() => {
            this.editAccId = 0;
            if (this.editCatId === c.id) {
              this.editCatId = 0;
            } else {
              this.editCatId = c.id;
              this.catNameText = c.name;
            }
          })
        Text('删除')
          .fontSize(12)
          .fontColor('#E5484D')
          .padding({ left: 6, right: 6 })
          .onClick(() => {
            this.askDeleteCat(c);
          })
      }
      .width('100%')
      .padding({ top: 11, bottom: 11 })

      if (this.editCatId === c.id) {
        Row({ space: 8 }) {
          TextInput({ text: this.catNameText, placeholder: '分类名' })
            .height(40)
            .layoutWeight(1)
            .onChange((v: string) => {
              this.catNameText = v;
            })
          Button('保存')
            .height(40)
            .fontSize(13)
            .onClick(() => {
              this.saveCatName(c.id);
            })
          Button('取消')
            .height(40)
            .fontSize(13)
            .backgroundColor('#F2F3F5')
            .fontColor('#4B5563')
            .onClick(() => {
              this.editCatId = 0;
            })
        }
        .width('100%')
        .padding({ bottom: 10 })
      }
    }
    .width('100%')
  }

  @Builder
  accountPanel() {
    Column({ space: 12 }) {
      Column({ space: 8 }) {
        ForEach(this.accounts, (a: AccountStat, index: number) => {
          Column() {
            this.accountRow(a, index, this.accounts.length)
            Divider().color('#F0F1F3')
          }
        }, (a: AccountStat) => `acc_${a.id}-${a.name}-${a.type}-${a.txnCount}-${a.balanceCents}`)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .borderRadius(16)
      .backgroundColor(Color.White)

      if (this.addingAcc) {
        Column({ space: 10 }) {
          TextInput({ text: this.newAccName, placeholder: '账户名，比如「交通银行(8899)」' })
            .height(42)
            .onChange((v: string) => {
              this.newAccName = v;
            })
          Text('类型').fontSize(12).fontColor('#9CA3AF').width('100%')
          this.accTypeRow()
          TextInput({ text: this.newAccBalance, placeholder: '当前余额（元），可空' })
            .type(InputType.NUMBER_DECIMAL)
            .height(42)
            .onChange((v: string) => {
              this.newAccBalance = v;
            })
          Row({ space: 10 }) {
            Button('创建')
              .height(42)
              .layoutWeight(1)
              .enabled(!this.busy)
              .onClick(() => {
                this.saveNewAcc();
              })
            Button('取消')
              .height(42)
              .layoutWeight(1)
              .fontSize(14)
              .backgroundColor('#F2F3F5')
              .fontColor('#4B5563')
              .onClick(() => {
                this.addingAcc = false;
                this.newAccName = '';
                this.newAccBalance = '';
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundColor(Color.White)
      } else {
        Button('+ 新建账户')
          .width('100%')
          .height(46)
          .fontSize(14)
          .backgroundColor(Color.White)
          .fontColor('#2563EB')
          .onClick(() => {
            this.addingAcc = true;
          })
      }

      Text('账户是「钱放在哪」，不是「用什么付」。余额改动会直接影响净资产。')
        .fontSize(11)
        .fontColor('#9CA3AF')
        .width('100%')
        .padding({ left: 4, right: 4 })
    }
    .width('100%')
  }

  /** 类型行：颜色点 + 名字 + 属性，编辑区展开改名与换色 */
  @Builder
  typeRowPanel(t: AccTypeRow) {
    Column() {
      Row({ space: 8 }) {
        Row()
          .width(10)
          .height(10)
          .borderRadius(5)
          .backgroundColor(t.color)
        Column({ space: 2 }) {
          Text(t.name)
            .fontSize(14)
            .fontColor('#1F2937')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${t.isLiability === 1 ? '负债' : '资产'} · ${t.isBuiltin === 1 ? '内置' : '自定义'} · ${t.includeInNetDefault === 1 ? '默认计入净值' : '默认不计入'}`)
            .fontSize(11)
            .fontColor('#9CA3AF')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('编辑')
          .fontSize(12)
          .fontColor('#2563EB')
          .padding({ left: 6, right: 4 })
          .onClick(() => {
            if (this.editTypeId === t.id) {
              this.editTypeId = 0;
            } else {
              this.editTypeId = t.id;
              this.typeNameText = t.name;
              this.typeColorText = t.color;
            }
          })
        if (t.isBuiltin === 0) {
          Text('删除')
            .fontSize(12)
            .fontColor('#E5484D')
            .padding({ left: 4, right: 4 })
            .onClick(() => {
              this.askDeleteType(t);
            })
        }
      }
      .width('100%')
      .padding({ top: 11, bottom: 11 })

      if (this.editTypeId === t.id) {
        Column({ space: 8 }) {
          TextInput({ text: this.typeNameText, placeholder: '类型名' })
            .height(40)
            .onChange((v: string) => {
              this.typeNameText = v;
            })
          Text('颜色')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .width('100%')
          Row({ space: 8 }) {
            ForEach(TYPE_COLORS, (c: string) => {
              Row()
                .width(22)
                .height(22)
                .borderRadius(11)
                .backgroundColor(c)
                .border({ width: this.typeColorText === c ? 3 : 0, color: '#1F2937' })
                .onClick(() => {
                  this.typeColorText = c;
                })
            }, (c: string) => `tc_${c}-${this.typeColorText === c}`)
          }
          .width('100%')

          Row({ space: 10 }) {
            Button('保存')
              .height(40)
              .layoutWeight(1)
              .fontSize(13)
              .onClick(() => {
                this.saveTypeEdit(t.id);
              })
            Button('取消')
              .height(40)
              .layoutWeight(1)
              .fontSize(13)
              .backgroundColor('#F2F3F5')
              .fontColor('#4B5563')
              .onClick(() => {
                this.editTypeId = 0;
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ bottom: 12 })
      }
    }
    .width('100%')
  }

  /** 类型管理的面板 */
  @Builder
  typePanel() {
    Column({ space: 12 }) {
      Column({ space: 8 }) {
        ForEach(this.types, (t: AccTypeRow) => {
          Column() {
            this.typeRowPanel(t)
            Divider().color('#F0F1F3')
          }
        }, (t: AccTypeRow) => `tp_${t.id}-${t.name}-${t.color}-${t.isLiability}-${this.editTypeId === t.id}-${this.typeColorText}`)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .borderRadius(16)
      .backgroundColor(Color.White)

      if (this.addingType) {
        Column({ space: 10 }) {
          TextInput({ text: this.newTypeName, placeholder: '类型名，比如「车位」「借给朋友」' })
            .height(42)
            .onChange((v: string) => {
              this.newTypeName = v;
            })
          Text('颜色')
            .fontSize(12)
            .fontColor('#9CA3AF')
            .width('100%')
          Row({ space: 8 }) {
            ForEach(TYPE_COLORS, (c: string) => {
              Row()
                .width(24)
                .height(24)
                .borderRadius(12)
                .backgroundColor(c)
                .border({ width: this.newTypeColor === c ? 3 : 0, color: '#1F2937' })
                .onClick(() => {
                  this.newTypeColor = c;
                })
            }, (c: string) => `ntc_${c}-${this.newTypeColor === c}`)
          }
          .width('100%')

          Text('这属于').fontSize(12).fontColor('#9CA3AF').width('100%')
          Row({ space: 8 }) {
            Text('资产（我有的）')
              .fontSize(13)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.newTypeLiab === 0 ? '#2563EB' : '#F2F3F5')
              .fontColor(this.newTypeLiab === 0 ? Color.White : '#4B5563')
              .onClick(() => {
                this.newTypeLiab = 0;
              })
            Text('负债（我欠的）')
              .fontSize(13)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.newTypeLiab === 1 ? '#2563EB' : '#F2F3F5')
              .fontColor(this.newTypeLiab === 1 ? Color.White : '#4B5563')
              .onClick(() => {
                this.newTypeLiab = 1;
              })
          }
          .width('100%')

          Text('新账户默认').fontSize(12).fontColor('#9CA3AF').width('100%')
          Row({ space: 8 }) {
            Text('计入净值')
              .fontSize(13)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.newTypeIncNet === 1 ? '#2563EB' : '#F2F3F5')
              .fontColor(this.newTypeIncNet === 1 ? Color.White : '#4B5563')
              .onClick(() => {
                this.newTypeIncNet = 1;
              })
            Text('不计入净值')
              .fontSize(13)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .borderRadius(14)
              .backgroundColor(this.newTypeIncNet === 0 ? '#2563EB' : '#F2F3F5')
              .fontColor(this.newTypeIncNet === 0 ? Color.White : '#4B5563')
              .onClick(() => {
                this.newTypeIncNet = 0;
              })
          }
          .width('100%')

          Row({ space: 10 }) {
            Button('创建')
              .height(42)
              .layoutWeight(1)
              .enabled(!this.busy)
              .onClick(() => {
                this.saveNewType();
              })
            Button('取消')
              .height(42)
              .layoutWeight(1)
              .fontSize(14)
              .backgroundColor('#F2F3F5')
              .fontColor('#4B5563')
              .onClick(() => {
                this.addingType = false;
                this.newTypeName = '';
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundColor(Color.White)
      } else {
        Button('+ 新建类型')
          .width('100%')
          .height(46)
          .fontSize(14)
          .backgroundColor(Color.White)
          .fontColor('#2563EB')
          .onClick(() => {
            this.addingType = true;
          })
      }

      Text('类型决定两件事：算资产还是算负债、在资产页归到哪一组。内置类型只读，自定义的可以随便改；把已有账户归到新类型后，它的余额还是原来的数，只是换个组显示。')
        .fontSize(11)
        .fontColor('#9CA3AF')
        .width('100%')
        .padding({ left: 4, right: 4 })
    }
    .width('100%')
  }

  @Builder
  categoryPanel() {
    Column({ space: 12 }) {
      Column({ space: 8 }) {
        ForEach(this.cats, (c: CategoryStat, index: number) => {
          Column() {
            this.catRow(c, index, this.cats.length)
            Divider().color('#F0F1F3')
          }
        }, (c: CategoryStat) => `cat_${c.id}-${c.name}-${c.kind}-${c.txnCount}`)
      }
      .width('100%')
      .padding({ left: 14, right: 14 })
      .borderRadius(16)
      .backgroundColor(Color.White)

      if (this.addingCat) {
        Column({ space: 10 }) {
          TextInput({ text: this.newCatName, placeholder: '分类名，比如「健身」' })
            .height(42)
            .onChange((v: string) => {
              this.newCatName = v;
            })
          Text('归到哪一类').fontSize(12).fontColor('#9CA3AF').width('100%')
          this.catKindRow()
          Row({ space: 10 }) {
            Button('创建')
              .height(42)
              .layoutWeight(1)
              .enabled(!this.busy)
              .onClick(() => {
                this.saveNewCat();
              })
            Button('取消')
              .height(42)
              .layoutWeight(1)
              .fontSize(14)
              .backgroundColor('#F2F3F5')
              .fontColor('#4B5563')
              .onClick(() => {
                this.addingCat = false;
                this.newCatName = '';
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundColor(Color.White)
      } else {
        Button('+ 新建分类')
          .width('100%')
          .height(46)
          .fontSize(14)
          .backgroundColor(Color.White)
          .fontColor('#2563EB')
          .onClick(() => {
            this.addingCat = true;
          })
      }

      Text('「不计收支」用于内部划转、还款这类过账，不算进收支统计。')
        .fontSize(11)
        .fontColor('#9CA3AF')
        .width('100%')
        .padding({ left: 4, right: 4 })
    }
    .width('100%')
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
        Text('账户与分类')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('查重 ›')
          .fontSize(14)
          .fontColor('#2563EB')
          .width(56)
          .textAlign(TextAlign.End)
          .onClick(() => {
            this.getUIContext().getRouter().pushUrl({ url: 'pages/DupClean' });
          })
      }
      .width('100%')
      .height(48)
      .padding({ left: 14, right: 14 })

      Row({ space: 8 }) {
        Text(`账户 ${this.accounts.length}`)
          .fontSize(13)
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(this.tab === 0 ? '#2563EB' : '#FFFFFF')
          .fontColor(this.tab === 0 ? Color.White : '#4B5563')
          .onClick(() => {
            this.tab = 0;
            this.editCatId = 0;
            this.addingCat = false;
          })
        Text(`分类 ${this.cats.length}`)
          .fontSize(13)
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(this.tab === 1 ? '#2563EB' : '#FFFFFF')
          .fontColor(this.tab === 1 ? Color.White : '#4B5563')
          .onClick(() => {
            this.tab = 1;
            this.editAccId = 0;
            this.addingAcc = false;
            this.typeEditAccId = 0;
          })
        Text(`类型 ${this.types.length}`)
          .fontSize(13)
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .backgroundColor(this.tab === 2 ? '#2563EB' : '#FFFFFF')
          .fontColor(this.tab === 2 ? Color.White : '#4B5563')
          .onClick(() => {
            this.tab = 2;
            this.editAccId = 0;
            this.editCatId = 0;
            this.addingAcc = false;
            this.addingCat = false;
            this.typeEditAccId = 0;
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, bottom: 10 })

      Scroll() {
        Column() {
          if (this.tab === 0) {
            this.accountPanel()
          } else if (this.tab === 1) {
            this.categoryPanel()
          } else {
            this.typePanel()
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
