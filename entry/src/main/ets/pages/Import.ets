import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { promptAction, router } from '@kit.ArkUI';
import { DBManager } from '../data/DBManager';
import { AliBillParser } from '../data/AliBillParser';
import { WxBillParser } from '../data/WxBillParser';
import { XlsxReader } from '../data/XlsxReader';
import { Importer, ImportStat } from '../data/Importer';
import { ParsedTxn, Direction, TxnSource } from '../data/Models';

@Entry
@Component
struct ImportPage {
  @StorageLink('hideAmount') hideAmount: boolean = true;
  @State parsed: ParsedTxn[] = [];
  @State sourceLabel: string = '';
  @State busy: boolean = false;
  @State message: string = '选择账单文件后先看预览，确认无误再导入';
  @State result: ImportStat | null = null;

  async aboutToAppear(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
  }

  money(cents: number): string {
    if (this.hideAmount) {
      return '***';
    }
    const yuan = Math.floor(cents / 100);
    const fen = (cents % 100).toString().padStart(2, '0');
    return `¥${yuan}.${fen}`;
  }

  countOf(direction: string): number {
    let n = 0;
    for (let i = 0; i < this.parsed.length; i++) {
      if (this.parsed[i].direction === direction) {
        n++;
      }
    }
    return n;
  }

  sumOf(direction: string): number {
    let s = 0;
    for (let i = 0; i < this.parsed.length; i++) {
      if (this.parsed[i].direction === direction) {
        s += this.parsed[i].amountCents;
      }
    }
    return s;
  }

  pickCsv(): void {
    this.doPick(['.csv', '.txt'], 'ALIPAY');
  }

  pickXlsx(): void {
    this.doPick(['.xlsx'], 'WECHAT');
  }

  async doPick(suffixes: string[], kind: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      options.fileSuffixFilters = suffixes;
      const docPicker = new picker.DocumentViewPicker(this.getUIContext().getHostContext() as common.UIAbilityContext);
      const uris = await docPicker.select(options);
      if (uris === undefined || uris.length === 0) {
        this.message = '没有选择文件';
        return;
      }
      const uri = uris[0];
      if (kind === 'ALIPAY') {
        const bytes = await this.readAllBytes(uri);
        if (this.isZipBytes(bytes)) {
          // 有些云盘里的「csv」其实是 WPS 另存的 xlsx，按内容走表格解析
          const rows = await this.readXlsxRowsFromBytes(bytes);
          this.parsed = AliBillParser.parseRows(rows);
          this.sourceLabel = '支付宝 XLSX';
        } else {
          this.parsed = AliBillParser.parse(this.decodeBill(bytes));
          this.sourceLabel = '支付宝 CSV';
        }
        if (this.parsed.length === 0) {
          this.message = bytes.length === 0
            ? '这个文件没读到内容（云盘文件可能还没下载到本机），先在文件管理里下载再选'
            : '没解析出任何交易，确认选的是支付宝「交易明细」导出的账单';
        } else {
          this.message = `支付宝：识别 ${this.parsed.length} 笔，检查后点导入`;
        }
      } else {
        const rows = await this.readXlsxRows(uri);
        this.parsed = WxBillParser.parse(rows);
        this.sourceLabel = '微信 XLSX';
        if (this.parsed.length === 0) {
          this.message = '没解析出任何交易，确认选的是微信导出的 xlsx（解压后的原文件）';
        } else {
          this.message = `微信：识别 ${this.parsed.length} 笔，检查后点导入`;
        }
      }
      this.result = null;
    } catch (err) {
      const e = err as Error;
      this.message = `读取失败：${e.message}`;
    } finally {
      this.busy = false;
    }
  }

  /**
   * 支付宝账单是 GB18030/GBK，也有网页版导出是 UTF-8。
   * 按「能解出表头关键字」判定，先 GBK 再 UTF-8，两个都不中就当解码失败。
   */
  async readTextBill(uri: string): Promise<string> {
    return this.decodeBill(await this.readAllBytes(uri));
  }

  /** 支付宝账单解码：GBK 优先，认出表头才算数，再退回 UTF-8 / GBK 兜底 */
  private decodeBill(bytes: Uint8Array): string {
    let chosen = '';
    const encodings: string[] = ['gbk', 'utf-8'];
    for (let i = 0; i < encodings.length; i++) {
      try {
        const decoder = util.TextDecoder.create(encodings[i]);
        const text = decoder.decodeToString(bytes);
        if (text.indexOf('交易时间') >= 0 || text.indexOf('交易分类') >= 0) {
          chosen = text;
          break;
        }
      } catch (e) {
      }
    }
    if (chosen === '') {
      try {
        chosen = util.TextDecoder.create('gbk').decodeToString(bytes);
      } catch (e) {
        chosen = '';
      }
    }
    return chosen;
  }

  async readAllBuffer(uri: string): Promise<ArrayBuffer> {
    const bytes = await this.readAllBytes(uri);
    return bytes.buffer;
  }

  /**
   * 整个文件读成字节。云盘/第三方来源的 stat 大小并不可信（可能只报已缓存那一段），
   * 所以不看 size，直接从文件指针一路读到读不出数据为止。
   * 同时用「总字节上限 + 轮次上限 + 重复块检测」三重兜底，任何情况下都不会无限转下去；
   * 全程异步，不阻塞主线程。
   */
  async readAllBytes(uri: string): Promise<Uint8Array> {
    const file = await fs.open(uri, fs.OpenMode.READ_ONLY);
    const chunkSize = 64 * 1024;
    const chunk = new ArrayBuffer(chunkSize);
    const head = new Uint8Array(chunk);
    const maxBytes = 32 * 1024 * 1024;
    const maxRounds = 512;
    const pieces: Uint8Array[] = [];
    let total = 0;
    let lastKey = '';
    try {
      for (let round = 0; round < maxRounds; round++) {
        let n = 0;
        try {
          n = await fs.read(file.fd, chunk);
        } catch (e) {
          break;
        }
        if (n <= 0) {
          break;
        }
        // 有些 provider 不推进文件指针，会反复吐同一块，认出来就别再转了
        let key = `${n}:`;
        for (let k = 0; k < 8 && k < n; k++) {
          key = `${key}${head[k]},`;
        }
        if (key === lastKey) {
          break;
        }
        lastKey = key;
        pieces.push(new Uint8Array(chunk.slice(0, n)));
        total += n;
        if (total >= maxBytes) {
          break;
        }
      }
    } finally {
      try {
        await fs.close(file);
      } catch (e) {
      }
    }
    const out = new Uint8Array(new ArrayBuffer(total));
    let pos = 0;
    for (let i = 0; i < pieces.length; i++) {
      out.set(pieces[i], pos);
      pos += pieces[i].length;
    }
    return out;
  }

  /** 直接从字节判断是不是 zip（xlsx 本质是 zip）：看魔数 PK\x03\x04 */
  private isZipBytes(b: Uint8Array): boolean {
    return b.length >= 4 && b[0] === 0x50 && b[1] === 0x4b && b[2] === 0x03 && b[3] === 0x04;
  }

  /** xlsx 本质是 zip：先落一份 .zip 到沙箱，再解压读 sheet1 */
  async readXlsxRowsFromBytes(bytes: Uint8Array): Promise<string[][]> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const stamp = Date.now().toString();
    const zipPath = `${ctx.cacheDir}/bill_${stamp}.zip`;
    const out = fs.openSync(zipPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(out.fd, bytes.buffer as ArrayBuffer);
    fs.closeSync(out);
    return await XlsxReader.readFirstSheet(zipPath, `${ctx.cacheDir}/bill_${stamp}`);
  }

  /** xlsx 本质是 zip：先落一份 .zip 到沙箱，再解压读 sheet1 */
  async readXlsxRows(uri: string): Promise<string[][]> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const buf = await this.readAllBuffer(uri);
    const stamp = Date.now().toString();
    const zipPath = `${ctx.cacheDir}/bill_${stamp}.zip`;
    const out = fs.openSync(zipPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(out.fd, buf);
    fs.closeSync(out);
    const outDir = `${ctx.cacheDir}/bill_${stamp}`;
    return await XlsxReader.readFirstSheet(zipPath, outDir);
  }

  async doImport(): Promise<void> {
    if (this.busy || this.parsed.length === 0) {
      return;
    }
    this.busy = true;
    this.message = '正在写入…';
    try {
      const stat = await Importer.run(this.parsed);
      this.result = stat;
      this.message = '导入完成，回首页看流水';
      this.parsed = [];
      this.getUIContext().getPromptAction().showToast({ message: `已导入 ${stat.inserted} 笔` });
    } catch (err) {
      const e = err as Error;
      this.message = `导入失败：${e.message}`;
    } finally {
      this.busy = false;
    }
  }

  @Builder
  statLine(label: string, value: string, color: string) {
    Row() {
      Text(label).fontSize(13).fontColor('#6B7280').layoutWeight(1)
      Text(value).fontSize(13).fontColor(color)
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }

  @Builder
  previewCard() {
    Column() {
      this.statLine('来源', this.sourceLabel, '#1F2937')
      this.statLine('识别笔数', `${this.parsed.length}`, '#1F2937')
      this.statLine('支出', `${this.countOf(Direction.OUT)} 笔 / ${this.money(this.sumOf(Direction.OUT))}`, '#E5484D')
      this.statLine('收入', `${this.countOf(Direction.IN)} 笔 / ${this.money(this.sumOf(Direction.IN))}`, '#12A150')
      this.statLine('中性交易（不记账）', `${this.countOf('NEUTRAL')} 笔`, '#9CA3AF')

      Divider().color('#F0F1F3').margin({ top: 8, bottom: 8 })
      Text('前 10 笔预览')
        .fontSize(12)
        .fontColor('#9CA3AF')
        .width('100%')
        .padding({ bottom: 4 })

      ForEach(this.parsed.slice(0, 10), (t: ParsedTxn, index: number) => {
        Row({ space: 8 }) {
          Text(t.peer !== '' ? t.peer : t.desc)
            .fontSize(12)
            .fontColor('#4B5563')
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(t.direction === Direction.IN ? `+${this.money(t.amountCents)}`
            : (t.direction === Direction.OUT ? `-${this.money(t.amountCents)}` : '中性'))
            .fontSize(12)
            .fontColor(t.direction === Direction.IN ? '#12A150' : '#6B7280')
        }
        .width('100%')
        .padding({ top: 4, bottom: 4 })
      }, (t: ParsedTxn, index: number) => `${t.source}_${t.orderNo}_${index}`)

      Button(this.busy ? '处理中…' : '确认导入')
        .width('100%')
        .height(44)
        .margin({ top: 12 })
        .backgroundColor('#2563EB')
        .enabled(!this.busy)
        .onClick(() => {
          this.doImport();
        })
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(Color.White)
  }

  @Builder
  resultCard(stat: ImportStat) {
    Column() {
      Text('导入结果').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#1F2937')
        .width('100%').padding({ bottom: 6 })
      this.statLine('新增流水', `${stat.inserted} 笔`, '#1F2937')
      this.statLine('重复跳过', `${stat.duplicated} 笔`, '#9CA3AF')
      this.statLine('与已记的合并', `${stat.merged} 笔`, stat.merged > 0 ? '#2563EB' : '#9CA3AF')
      this.statLine('关闭/失败跳过', `${stat.closed} 笔`, '#9CA3AF')
      this.statLine('中性交易跳过', `${stat.neutral} 笔`, '#9CA3AF')
      this.statLine('入账支出', this.money(stat.expenseCents), '#E5484D')
      this.statLine('入账收入', this.money(stat.incomeCents), '#12A150')
      this.statLine('待人工分类', `${stat.pending} 笔`, stat.pending > 0 ? '#F59E0B' : '#9CA3AF')
      this.statLine('未识别账户', `${stat.unknownAccount} 笔`, stat.unknownAccount > 0 ? '#F59E0B' : '#9CA3AF')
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
        Text('导入账单')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('    ').fontSize(15)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 8 }) {
            Text(this.message)
              .fontSize(12)
              .fontColor('#6B7280')
              .width('100%')
            Row({ space: 10 }) {
              Button('选支付宝 CSV')
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .backgroundColor('#2563EB')
                .enabled(!this.busy)
                .onClick(() => {
                  this.pickCsv();
                })
              Button('选微信 XLSX')
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .backgroundColor('#12A150')
                .enabled(!this.busy)
                .onClick(() => {
                  this.pickXlsx();
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          if (this.parsed.length > 0) {
            this.previewCard()
          }

          if (this.result !== null) {
            this.resultCard(this.result)
          }

          Column() {
            Text('口径说明').fontSize(13).fontColor('#6B7280').width('100%').padding({ bottom: 4 })
            Text('· 抵扣型红包、立减券只减少实付，不算收支；现金红包到账算收入\n' +
              '· 「/」这类中性交易（零钱通存取、提现）不记账，避免虚增\n' +
              '· 转给他人的钱算支出，单独归「转给他人」\n' +
              '· 银行流水不导入，余额回首页手动校准')
              .fontSize(12)
              .fontColor('#9CA3AF')
              .width('100%')
              .lineHeight(20)
          }
          .width('100%')
          .padding(16)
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
