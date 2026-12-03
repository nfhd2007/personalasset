import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { DBManager } from '../data/DBManager';
import { AutoRuleRow, CategoryRow } from '../data/Models';

/**
 * 识别规则页：对应参考图里「识别规则 N 条 ›」。
 * 一条规则 = 名称 + 匹配词（用 | 分隔）+ 用途（归到某分类 / 直接不认）。
 */
@Entry
@Component
struct AutoRulesPage {
  @State rules: AutoRuleRow[] = [];
  @State cats: CategoryRow[] = [];
  @State catOptions: SelectOption[] = [{ value: '选分类' }];
  @State editId: number = 0;
  @State adding: boolean = false;
  @State fName: string = '';
  @State fPattern: string = '';
  @State fKind: string = 'category';
  @State fCatIndex: number = 0;
  @State topInset: number = 0;
  @State saving: boolean = false;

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
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    this.cats = await DBManager.listCategories();
    const opts: SelectOption[] = [{ value: '选分类' }];
    for (let i = 0; i < this.cats.length; i++) {
      opts.push({ value: this.cats[i].name });
    }
    this.catOptions = opts;
    this.rules = await DBManager.listAutoRules();
  }

  catNameOf(id: number): string {
    for (let i = 0; i < this.cats.length; i++) {
      if (this.cats[i].id === id) {
        return this.cats[i].name;
      }
    }
    return '未指定分类';
  }

  startAdd(): void {
    this.adding = true;
    this.editId = 0;
    this.fName = '';
    this.fPattern = '';
    this.fKind = 'category';
    this.fCatIndex = 0;
  }

  startEdit(r: AutoRuleRow): void {
    this.adding = false;
    this.editId = r.id;
    this.fName = r.name;
    this.fPattern = r.pattern;
    this.fKind = r.kind;
    this.fCatIndex = 0;
    for (let i = 0; i < this.cats.length; i++) {
      if (this.cats[i].id === r.targetId) {
        this.fCatIndex = i + 1;
      }
    }
  }

  cancelEdit(): void {
    this.adding = false;
    this.editId = 0;
  }

  async saveForm(): Promise<void> {
    if (this.saving) {
      return;
    }
    const pattern = this.fPattern.trim();
    if (pattern === '') {
      this.getUIContext().getPromptAction().showToast({ message: '匹配词不能空着' });
      return;
    }
    let targetId = 0;
    if (this.fKind === 'category') {
      if (this.fCatIndex === 0) {
        this.getUIContext().getPromptAction().showToast({ message: '先选一个分类' });
        return;
      }
      targetId = this.cats[this.fCatIndex - 1].id;
    }
    const name = this.fName.trim() !== '' ? this.fName.trim() : pattern.split('|')[0];
    this.saving = true;
    try {
      if (this.editId > 0) {
        await DBManager.updateAutoRule(this.editId, name, this.fKind, pattern, targetId);
      } else {
        await DBManager.addAutoRule(name, this.fKind, pattern, targetId);
      }
      this.adding = false;
      this.editId = 0;
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: '规则已保存' });
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({ message: '保存失败' });
    } finally {
      this.saving = false;
    }
  }

  askDelete(id: number): void {
    this.getUIContext().showAlertDialog({
      title: '删掉这条规则？',
      message: '删掉后识别时会退回内置关键词判断。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#E5484D',
        action: () => {
          this.doDelete(id);
        }
      }
    });
  }

  async doDelete(id: number): Promise<void> {
    await DBManager.deleteAutoRule(id);
    this.editId = 0;
    await this.load();
  }

  async toggleRule(r: AutoRuleRow, on: boolean): Promise<void> {
    await DBManager.setAutoRuleEnabled(r.id, on ? 1 : 0);
    await this.load();
  }

  @Builder
  kindChip(label: string, key: string) {
    Text(label)
      .fontSize(13)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .borderRadius(14)
      .backgroundColor(this.fKind === key ? '#2563EB' : '#F2F3F5')
      .fontColor(this.fKind === key ? Color.White : '#4B5563')
      .onClick(() => {
        this.fKind = key;
      })
  }

  @Builder
  formPanel() {
    Column({ space: 12 }) {
      Text(this.editId > 0 ? '编辑规则' : '新建规则')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor('#1F2937')
        .width('100%')

      Column({ space: 6 }) {
        Text('名称').fontSize(12).fontColor('#9CA3AF').width('100%')
        TextInput({ text: this.fName, placeholder: '例如：外卖' })
          .fontSize(14)
          .height(42)
          .backgroundColor('#F5F6F8')
          .onChange((v: string) => {
            this.fName = v;
          })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Column({ space: 6 }) {
        Text('匹配词').fontSize(12).fontColor('#9CA3AF').width('100%')
        TextInput({ text: this.fPattern, placeholder: '多个用 | 隔开，例如：美团|饿了么|外卖' })
          .fontSize(14)
          .height(42)
          .backgroundColor('#F5F6F8')
          .onChange((v: string) => {
            this.fPattern = v;
          })
        Text('页面文字或商户名里出现任一个词就算命中')
          .fontSize(11)
          .fontColor('#9CA3AF')
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      Column({ space: 8 }) {
        Text('命中后').fontSize(12).fontColor('#9CA3AF').width('100%')
        Row({ space: 8 }) {
          this.kindChip('归到某个分类', 'category')
          this.kindChip('直接不认这笔', 'ignore')
        }
        .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      if (this.fKind === 'category') {
        Row({ space: 10 }) {
          Text('分类').fontSize(13).fontColor('#6B7280').width(40)
          Select(this.catOptions)
            .height(38)
            .font({ size: 14 })
            .optionFont({ size: 14 })
            .selected(this.fCatIndex)
            .value(this.fCatIndex === 0 ? '选分类' : this.cats[this.fCatIndex - 1].name)
            .backgroundColor('#F5F6F8')
            .layoutWeight(1)
            .onSelect((index: number) => {
              this.fCatIndex = index;
            })
        }
        .width('100%')
      }

      Row({ space: 10 }) {
        if (this.editId > 0) {
          Button('删除')
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .type(ButtonType.Normal)
            .backgroundColor('#F5F6F8')
            .fontColor('#E5484D')
            .onClick(() => {
              this.askDelete(this.editId);
            })
        }
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .fontSize(14)
          .backgroundColor('#F2F3F5')
          .fontColor('#4B5563')
          .onClick(() => {
            this.cancelEdit();
          })
        Button(this.saving ? '保存中…' : '保存')
          .layoutWeight(2)
          .height(40)
          .fontSize(14)
          .backgroundColor('#2563EB')
          .enabled(!this.saving)
          .onClick(() => {
            this.saveForm();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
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
        Text('识别规则')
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
          Column({ space: 4 }) {
            Text(`共 ${this.rules.length} 条`).fontSize(13).fontColor('#6B7280').width('100%')
            Text('识别顺序：你自己加的规则 → 同一个商户上次归的分类 → 内置关键词。')
              .fontSize(12)
              .fontColor('#9CA3AF')
              .width('100%')
              .lineHeight(19)
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          if (this.rules.length === 0 && !this.adding && this.editId === 0) {
            Column({ space: 6 }) {
              Text('还没有规则').fontSize(14).fontColor('#6B7280').width('100%')
              Text('不加也能用：认不出分类的会进「待归类」，回首页改一次就行。')
                .fontSize(12)
                .fontColor('#9CA3AF')
                .width('100%')
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor(Color.White)
          }

          ForEach(this.rules, (r: AutoRuleRow) => {
            Column({ space: 8 }) {
              Row({ space: 10 }) {
                Column({ space: 4 }) {
                  Text(r.name !== '' ? r.name : r.pattern)
                    .fontSize(15)
                    .fontColor('#1F2937')
                    .fontWeight(FontWeight.Medium)
                    .width('100%')
                  Text(`${r.kind === 'ignore' ? '命中就不认' : '归到「' + this.catNameOf(r.targetId) + '」'} · ${r.pattern}`)
                    .fontSize(12)
                    .fontColor('#9CA3AF')
                    .width('100%')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Toggle({ type: ToggleType.Switch, isOn: r.enabled === 1 })
                  .selectedColor('#2563EB')
                  .onChange((on: boolean) => {
                    this.toggleRule(r, on);
                  })
              }
              .width('100%')

              Row({ space: 8 }) {
                Text('编辑')
                  .fontSize(12)
                  .fontColor('#2563EB')
                  .padding({ top: 2, bottom: 2 })
                  .onClick(() => {
                    this.startEdit(r);
                  })
                Text('删除')
                  .fontSize(12)
                  .fontColor('#E5484D')
                  .padding({ top: 2, bottom: 2 })
                  .onClick(() => {
                    this.askDelete(r.id);
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor(Color.White)
          }, (r: AutoRuleRow) => `rule_${r.id}-${r.enabled}-${r.pattern}-${r.targetId}`)

          if (this.adding || this.editId > 0) {
            this.formPanel()
          } else {
            Button('+ 新建规则')
              .width('100%')
              .height(46)
              .fontSize(15)
              .type(ButtonType.Normal)
              .backgroundColor('#EEF2FF')
              .fontColor('#2563EB')
              .onClick(() => {
                this.startAdd();
              })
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
