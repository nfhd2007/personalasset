import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { DBManager, DupGroup, DupItem, DupScan } from '../data/DBManager';
import { Direction } from '../data/Models';

/**
 * 查重清理页：扫出账本里「同账户 + 同方向 + 同金额 + 时间贴近」的历史重复，
 * 每组挑一条留下，其余的删掉并把余额退回去。
 */
@Entry
@Component
struct DupCleanPage {
  @State groups: DupGroup[] = [];
  @State strictCount: number = 0;
  @State dayCount: number = 0;
  @State busy: boolean = false;
  @State scanned: boolean = false;
  @State topInset: number = 0;

  aboutToAppear(): void {
    this.measureSafeArea();
  }

  onPageShow(): void {
    if (!this.scanned) {
      this.scan();
    }
  }

  measureSafeArea(): void {
    window.getLastWindow(this.getUIContext().getHostContext() as common.Context).then((win: window.Window) => {
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(area.topRect.height);
    }).catch(() => {
      this.topInset = 0;
    });
  }

  async scan(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await this.loadGroups();
    } finally {
      this.busy = false;
    }
  }

  /** 真正去库的扫描（调用方自己管 busy 标记） */
  async loadGroups(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await DBManager.init(ctx);
      const res: DupScan = await DBManager.dupScan(180000);
      this.groups = res.groups;
      this.strictCount = res.strict;
      this.dayCount = res.day;
      this.scanned = true;
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `扫描失败：${e.message}` });
    }
  }

  money(cents: number): string {
    const yuan = Math.floor(cents / 100);
    const fen = (cents % 100).toString().padStart(2, '0');
    return `¥${yuan}.${fen}`;
  }

  signOf(g: DupGroup): string {
    return g.direction === Direction.IN ? '+' : '-';
  }

  pick(g: DupGroup, item: DupItem): void {
    g.keepId = item.id;
    for (let i = 0; i < g.items.length; i++) {
      g.items[i].keep = g.items[i].id === item.id;
    }
    this.groups = this.groups.slice();
  }

  async mergeOne(g: DupGroup): Promise<void> {
    if (this.busy) {
      return;
    }
    const drops: number[] = [];
    for (let i = 0; i < g.items.length; i++) {
      if (g.items[i].id !== g.keepId) {
        drops.push(g.items[i].id);
      }
    }
    if (drops.length === 0) {
      return;
    }
    this.busy = true;
    try {
      const n = await DBManager.mergeDup(g.keepId, drops);
      this.groups = [];
      this.scanned = false;
      await this.loadGroups();
      this.getUIContext().getPromptAction().showToast({ message: `合并好了，删掉 ${n} 条，余额已退回` });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `合并失败：${e.message}` });
    } finally {
      this.busy = false;
    }
  }

  async mergeAllStrict(): Promise<void> {
    if (this.busy || this.strictCount === 0) {
      return;
    }
    const plan: DupGroup[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].kind === 'strict') {
        plan.push(this.groups[i]);
      }
    }
    this.busy = true;
    try {
      let total = 0;
      for (let i = 0; i < plan.length; i++) {
        const g = plan[i];
        const drops: number[] = [];
        for (let j = 0; j < g.items.length; j++) {
          if (g.items[j].id !== g.keepId) {
            drops.push(g.items[j].id);
          }
        }
        if (drops.length > 0) {
          total += await DBManager.mergeDup(g.keepId, drops);
        }
      }
      this.groups = [];
      this.scanned = false;
      await this.loadGroups();
      this.getUIContext().getPromptAction().showToast({ message: `清掉 ${total} 条重复，余额已退回` });
    } catch (err) {
      const e = err as Error;
      this.getUIContext().getPromptAction().showToast({ message: `清理失败：${e.message}` });
    } finally {
      this.busy = false;
    }
  }

  @Builder
  itemRow(g: DupGroup, item: DupItem) {
    Row({ space: 10 }) {
      Text(item.keep ? '●' : '○')
        .fontSize(16)
        .fontColor(item.keep ? '#2563EB' : '#D1D5DB')
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(item.clock)
            .fontSize(13)
            .fontColor('#1F2937')
          Text(item.sourceLabel)
            .fontSize(10)
            .fontColor(item.manualLike ? '#2563EB' : '#12A150')
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor(item.manualLike ? '#EFF4FF' : '#EAF7EF')
        }
        .width('100%')

        Text(`${item.catName}${item.peer !== '' ? ' · ' + item.peer : ''}`)
          .fontSize(11)
          .fontColor('#9CA3AF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ top: 9, bottom: 9 })
    .onClick(() => {
      this.pick(g, item);
    })
  }

  @Builder
  groupCard(g: DupGroup) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(`${g.direction === Direction.IN ? '收入' : '支出'} ${this.money(g.amountCents)}`)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(g.direction === Direction.IN ? '#12A150' : '#1F2937')
        Text(g.kind === 'strict' ? '时间贴近' : '同日同额')
          .fontSize(10)
          .fontColor(g.kind === 'strict' ? '#B45309' : '#6B7280')
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(6)
          .backgroundColor(g.kind === 'strict' ? '#FEF3C7' : '#F3F4F6')
        Blank()
      }
      .width('100%')

      Text(`${g.accountName} · ${g.dateLabel} · ${g.spanText}`)
        .fontSize(11)
        .fontColor('#9CA3AF')
        .width('100%')

      Divider().color('#F0F1F3')

      ForEach(g.items, (item: DupItem) => {
        this.itemRow(g, item)
      }, (item: DupItem) => `dup_${item.id}`)

      Row({ space: 10 }) {
        Text('点上面一行选留着哪条')
          .fontSize(11)
          .fontColor('#9CA3AF')
          .layoutWeight(1)
        Button(`合并本组（删 ${g.items.length - 1} 条）`)
          .type(ButtonType.Normal)
          .fontSize(12)
          .height(32)
          .fontColor(Color.White)
          .backgroundColor('#2563EB')
          .borderRadius(10)
          .onClick(() => {
            this.mergeOne(g);
          })
      }
      .width('100%')
      .padding({ top: 4 })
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
        Text('查重清理')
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
              Text(this.busy ? '扫描中…' : `贴近的 ${this.strictCount} 组 · 同日的 ${this.dayCount} 组`)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#1F2937')
                .layoutWeight(1)
              Text('重新扫描')
                .fontSize(13)
                .fontColor('#2563EB')
                .onClick(() => {
                  this.scanned = false;
                  this.scan();
                })
            }
            .width('100%')

            Text('口径：同账户 + 同方向 + 同金额。3 分钟内的算「时间贴近」，基本就是同一笔被记了两次；同一天但来源不同（手动/识别 vs 账单）单独列出，需要你确认。合并不改收支方向，只删多余的记录，并把当初加在余额上的那笔退回去。')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')

            if (this.strictCount > 0) {
              Button(`一键合并全部 ${this.strictCount} 组高置信`)
                .type(ButtonType.Normal)
                .fontSize(13)
                .height(38)
                .width('100%')
                .fontColor(Color.White)
                .backgroundColor('#12A150')
                .borderRadius(12)
                .margin({ top: 4 })
                .onClick(() => {
                  this.mergeAllStrict();
                })
            }
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          if (this.scanned && this.groups.length === 0) {
            Column() {
              Text('没扫到重复')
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
            ForEach(this.groups, (g: DupGroup) => {
              this.groupCard(g)
            }, (g: DupGroup) => `grp_${g.key}`)
          }

          Text('清理完后，如果余额和银行/微信里对不上，去资产页点每个账户后面的「校准」，按真实余额写一遍。')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .width('100%')
            .padding({ left: 4, right: 4, bottom: 8 })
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
