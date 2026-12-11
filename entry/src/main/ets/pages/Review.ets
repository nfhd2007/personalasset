import { common } from '@kit.AbilityKit';
import { promptAction, router, window } from '@kit.ArkUI';
import { DBManager, PendingGroup } from '../data/DBManager';
import { CategoryRow, Direction } from '../data/Models';

/**
 * 待归类页：把没归类的流水按「交易对方 + 收支方向」分组，
 * 点一行展开分类，点一下就把它那一串全归类。
 */
@Entry
@Component
struct ReviewPage {
  @StorageLink('hideAmount') hideAmount: boolean = false;
  @State groups: PendingGroup[] = [];
  @State pending: number = 0;
  @State categories: CategoryRow[] = [];
  @State expanded: string = '';
  @State busy: boolean = false;
  @State topInset: number = 0;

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

  async load(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    this.categories = await DBManager.listCategories();
    this.pending = await DBManager.pendingCount();
    this.groups = await DBManager.pendingGroups();
  }

  money(cents: number): string {
    if (this.hideAmount) {
      return '***';
    }
    const yuan = Math.floor(cents / 100);
    const fen = (cents % 100).toString().padStart(2, '0');
    return `¥${yuan}.${fen}`;
  }

  keyOf(g: PendingGroup): string {
    return `${g.peer}|${g.direction}`;
  }

  /** 支出组只给支出类分类，收入组只给收入类 */
  optionsFor(direction: string): CategoryRow[] {
    const kind = direction === Direction.IN ? 'income' : 'expense';
    const out: CategoryRow[] = [];
    for (let i = 0; i < this.categories.length; i++) {
      if (this.categories[i].kind === kind) {
        out.push(this.categories[i]);
      }
    }
    return out;
  }

  async doReclassify(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const n = await DBManager.reclassify();
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: n > 0 ? `自动归好 ${n} 笔` : '没有新的能自动归类' });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `重算失败：${e.message}` });
    } finally {
      this.busy = false;
    }
  }

  async assign(g: PendingGroup, cat: CategoryRow): Promise<void> {
    try {
      const n = await DBManager.assignPeer(g.peer, g.direction, cat.id);
      this.expanded = '';
      await this.load();
      this.getUIContext().getPromptAction().showToast({ message: `${n} 笔 → ${cat.name}` });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `归类失败：${e.message}` });
    }
  }

  @Builder
  chipRow(g: PendingGroup) {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.optionsFor(g.direction), (c: CategoryRow) => {
        Text(c.name)
          .fontSize(13)
          .fontColor('#2563EB')
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .margin({ right: 8, bottom: 8 })
          .borderRadius(14)
          .backgroundColor('#EFF4FF')
          .onClick(() => {
            this.assign(g, c);
          })
      }, (c: CategoryRow) => `cat_${c.id}`)
    }
    .width('100%')
    .padding({ top: 8 })
  }

  @Builder
  groupRow(g: PendingGroup) {
    Column() {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(g.peer !== '' ? g.peer : '（无交易对方）')
            .fontSize(14)
            .fontColor('#1F2937')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${g.count} 笔 · 最近 ${g.lastDate}`)
            .fontSize(11)
            .fontColor('#9CA3AF')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(`${g.direction === Direction.IN ? '+' : '-'}${this.money(g.amountCents).replace('¥', '')}`)
          .fontSize(14)
          .fontColor(g.direction === Direction.IN ? '#12A150' : '#1F2937')
        Text(this.expanded === this.keyOf(g) ? '收起' : '归类')
          .fontSize(12)
          .fontColor('#2563EB')
      }
      .width('100%')
      .padding({ top: 12, bottom: 12 })
      .onClick(() => {
        this.expanded = this.expanded === this.keyOf(g) ? '' : this.keyOf(g);
      })

      if (this.expanded === this.keyOf(g)) {
        this.chipRow(g)
      }
    }
    .width('100%')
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
        Text('待归类')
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
          Column({ space: 8 }) {
            Row() {
              Text(`待归类 ${this.pending} 笔`).fontSize(15).fontWeight(FontWeight.Medium).fontColor('#1F2937')
                .layoutWeight(1)
              Text(this.busy ? '处理中…' : '重算分类')
                .fontSize(13)
                .fontColor('#2563EB')
                .padding({ top: 6, bottom: 6 })
                .onClick(() => {
                  this.doReclassify();
                })
            }
            .width('100%')
            Text('点一行展开分类，点哪个分类就把这一串同对方的流水全归进去')
              .fontSize(12)
              .fontColor('#9CA3AF')
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          if (this.groups.length === 0) {
            Column() {
              Text('全部归好类了')
                .fontSize(14)
                .fontColor('#9CA3AF')
                .width('100%')
                .padding({ top: 20, bottom: 20 })
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding(16)
            .borderRadius(16)
            .backgroundColor(Color.White)
          } else {
            Column() {
              ForEach(this.groups, (g: PendingGroup) => {
                Column() {
                  this.groupRow(g)
                  Divider().color('#F0F1F3')
                }
              }, (g: PendingGroup) => this.keyOf(g))
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
            .borderRadius(16)
            .backgroundColor(Color.White)
          }
        }
        .padding({ left: 14, right: 14, top: 4, bottom: 24 })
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
