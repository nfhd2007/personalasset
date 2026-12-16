import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { textRecognition } from '@kit.CoreVisionKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { window } from '@kit.ArkUI';
import { DBManager } from '../data/DBManager';
import { AutoBook } from '../data/AutoBook';
import { ShareInbox } from '../data/ShareInbox';
import { AccountRow, CategoryRow, Direction, ParsedBill } from '../data/Models';

/**
 * 识别结果确认页：
 * 分享进来的文字、剪贴板文字、截图 OCR 出来的文字都走这里，
 * 先在本地/云端认出金额和商户，预填表单，人看一眼点「记一笔」。
 */
@Entry
@Component
struct AutoCapturePage {
  @State dir: string = Direction.OUT;
  @State amountText: string = '';
  @State peerText: string = '';
  @State noteText: string = '';
  @State dateStr: string = '';
  @State rawText: string = '';
  @State engine: string = '';
  @State hints: string = '';
  @State catOptions: SelectOption[] = [{ value: '待归类' }];
  @State accOptions: SelectOption[] = [{ value: '未指定' }];
  @State catIndex: number = 0;
  @State accIndex: number = 0;
  @State cats: CategoryRow[] = [];
  @State accs: AccountRow[] = [];
  @State busy: boolean = false;
  @State parsing: boolean = false;
  @State saved: boolean = false;
  @State rawOpen: boolean = false;
  @State needPick: boolean = false;
  @State topInset: number = 0;
  @State message: string = '';

  private imageUri: string = '';
  private shotKey: string = '';
  private parsedAt: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    window.getLastWindow(this.getUIContext().getHostContext() as common.Context).then((win: window.Window) => {
      const area = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.topInset = this.getUIContext().px2vp(area.topRect.height);
    }).catch(() => {
      this.topInset = 0;
    });
    const p = this.getUIContext().getRouter().getParams() as Record<string, Object>;
    let text = '';
    let mode = '';
    if (p !== undefined && p !== null) {
      const t = p['text'];
      const u = p['imageUri'];
      const m = p['mode'];
      const k = p['shotKey'];
      if (t !== undefined && t !== null) {
        text = String(t);
      }
      if (u !== undefined && u !== null) {
        this.imageUri = String(u);
      }
      if (m !== undefined && m !== null) {
        mode = String(m);
      }
      if (k !== undefined && k !== null) {
        this.shotKey = String(k);
      }
    }
    this.rawText = text;
    this.dateStr = DBManager.formatDate(Date.now());
    if (mode === 'auto') {
      // 桌面卡片/快捷方式进来：先读剪贴板，没有就让用户选截图
      this.readClipboard();
      return;
    }
    if (mode === 'fast') {
      // 极速记账点进来：文字已经在参数里，直接认
      if (text.trim() === '') {
        this.message = '这张截图没带文字进来，回上一页重新扫一次';
        return;
      }
      this.init(text);
      return;
    }
    // 从 ShareAbility 直接进来时没有路由参数，内容在 ShareInbox 里（可能还在解析）
    if (text.trim() === '' && this.imageUri === '') {
      this.waitShare(0);
    } else {
      this.rawText = text;
      this.init(text);
    }
  }

  /** 剪贴板里有账单文字就直接认，没有就让用户挑一张截图 */
  async readClipboard(): Promise<void> {
    try {
      const sys = pasteboard.getSystemPasteboard();
      const has = await sys.hasData();
      if (has) {
        const data = await sys.getData();
        const text = data.getPrimaryText();
        if (text !== undefined && text.trim() !== '') {
          this.rawText = text;
          this.init(text);
          return;
        }
      }
      this.message = '剪贴板里没有账单文字，从相册挑一张账单截图也一样能认';
      this.needPick = true;
    } catch (err) {
      this.message = '读剪贴板失败，可以从相册挑一张账单截图';
      this.needPick = true;
    }
  }

  /** 相册挑一张截图，走本地 OCR */
  async selectShot(): Promise<void> {
    if (this.parsing || this.busy) {
      return;
    }
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const picker = new photoAccessHelper.PhotoViewPicker();
      const res = await picker.select(options);
      if (res.photoUris === undefined || res.photoUris.length === 0) {
        return;
      }
      this.needPick = false;
      this.busy = true;
      this.message = '正在识别截图里的文字…';
      const ocrText = await this.ocr(res.photoUris[0]);
      this.busy = false;
      if (ocrText.trim() === '') {
        this.message = '图里没读出文字，换一张清楚点的截图试试';
        this.needPick = true;
        return;
      }
      this.rawText = ocrText;
      await this.doParse();
    } catch (err) {
      this.busy = false;
      this.getUIContext().getPromptAction().showToast({ message: '选图失败' });
    }
  }

  /** 轮询 ShareInbox：分享数据的解析是异步的，页面可能先起来 */
  waitShare(tries: number): void {
    const s = ShareInbox.take();
    if (s !== null) {
      this.rawText = s.text;
      if (s.imageUri !== '') {
        this.imageUri = s.imageUri;
      }
      this.init(s.text);
      return;
    }
    if (tries >= 16) {
      this.message = '没拿到分享的内容，也可以从相册挑一张账单截图';
      this.needPick = true;
      return;
    }
    setTimeout(() => {
      this.waitShare(tries + 1);
    }, 250);
  }

  async init(text: string): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DBManager.init(ctx);
    this.cats = await DBManager.listCategories();
    this.accs = await DBManager.listAccounts();
    const catOpts: SelectOption[] = [{ value: '待归类' }];
    for (let i = 0; i < this.cats.length; i++) {
      catOpts.push({ value: this.cats[i].name });
    }
    this.catOptions = catOpts;
    const accOpts: SelectOption[] = [{ value: '未指定' }];
    for (let i = 0; i < this.accs.length; i++) {
      accOpts.push({ value: this.accs[i].name });
    }
    this.accOptions = accOpts;

    if (this.imageUri !== '') {
      this.busy = true;
      this.message = '正在识别截图里的文字…';
      const ocrText = await this.ocr(this.imageUri);
      this.busy = false;
      if (ocrText.trim() === '') {
        this.message = '图里没读出文字，换一张清楚点的截图试试';
        return;
      }
      this.rawText = ocrText;
      text = ocrText;
    }
    if (text.trim() === '') {
      this.message = '没有拿到文字';
      return;
    }
    await this.doParse();
  }

  /** 本地 OCR：离线，不联网 */
  async ocr(uri: string): Promise<string> {
    let file: fs.File | null = null;
    let src: image.ImageSource | null = null;
    try {
      file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      src = image.createImageSource(file.fd);
      const pm = await src.createPixelMap();
      const cfg: textRecognition.TextRecognitionConfiguration = { isDirectionDetectionSupported: false };
      const info: textRecognition.VisionInfo = { pixelMap: pm };
      const out = await textRecognition.recognizeText(info, cfg);
      await src.release();
      pm.release();
      return out.value;
    } catch (err) {
      this.message = 'OCR 失败，可能这台设备不支持本地文字识别';
      return '';
    } finally {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (e) {
        }
      }
    }
  }

  async doParse(): Promise<void> {
    if (this.parsing) {
      return;
    }
    this.parsing = true;
    const bill: ParsedBill | null = await AutoBook.parse(this.rawText);
    this.parsing = false;
    if (bill === null) {
      this.engine = '';
      this.hints = '';
      this.message = '这段文字没认出金额，下面是空的，手动补一下也能记';
      return;
    }
    this.fill(bill);
    this.message = '';
  }

  fill(bill: ParsedBill): void {
    this.dir = bill.direction;
    this.amountText = this.yuanText(bill.amountCents);
    this.peerText = bill.peer;
    this.dateStr = DBManager.formatDate(bill.occurredAt);
    this.parsedAt = bill.occurredAt;
    this.engine = bill.engine;
    this.hints = bill.hints;

    let ci = 0;
    for (let i = 0; i < this.cats.length; i++) {
      if (this.cats[i].id === bill.categoryId) {
        ci = i + 1;
        break;
      }
    }
    this.catIndex = ci;

    let ai = 0;
    for (let i = 0; i < this.accs.length; i++) {
      if (this.accs[i].id === bill.accountId) {
        ai = i + 1;
        break;
      }
    }
    this.accIndex = ai;
  }

  yuanText(cents: number): string {
    const abs = Math.abs(cents);
    const yuan = Math.floor(abs / 100);
    const fen = (abs % 100).toString().padStart(2, '0');
    return `${yuan}.${fen}`;
  }

  parseCents(text: string): number {
    let s = text.trim();
    if (s.startsWith('¥')) {
      s = s.substring(1);
    }
    if (s === '' || !/^[0-9]+(\.[0-9]{1,2})?$/.test(s)) {
      return -1;
    }
    const v = Number.parseFloat(s);
    if (Number.isNaN(v) || v <= 0) {
      return -1;
    }
    return Math.round(v * 100);
  }

  dateValid(s: string): boolean {
    if (!/^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(s.trim())) {
      return false;
    }
    const parts = s.trim().split('-');
    const y = Number.parseInt(parts[0]);
    const m = Number.parseInt(parts[1]);
    const d = Number.parseInt(parts[2]);
    const dt = new Date(y, m - 1, d);
    return dt.getFullYear() === y && dt.getMonth() === m - 1 && dt.getDate() === d;
  }

  pickDate(): void {
    const parts = this.dateStr.trim().split('-');
    let sel = new Date();
    if (parts.length === 3) {
      const y = Number.parseInt(parts[0]);
      const m = Number.parseInt(parts[1]);
      const d = Number.parseInt(parts[2]);
      if (y > 1900 && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        sel = new Date(y, m - 1, d);
      }
    }
    this.getUIContext().showDatePickerDialog({
      start: new Date(2000, 0, 1),
      end: new Date(2100, 11, 31),
      selected: sel,
      onDateAccept: (value: Date) => {
        const mm = value.getMonth() + 1;
        const dd = value.getDate();
        this.dateStr = `${value.getFullYear()}-${mm < 10 ? '0' : ''}${mm}-${dd < 10 ? '0' : ''}${dd}`;
      }
    });
  }

  async save(): Promise<void> {
    if (this.saved || this.busy) {
      return;
    }
    const cents = this.parseCents(this.amountText);
    if (cents <= 0) {
      this.getUIContext().getPromptAction().showToast({ message: '金额要大于 0' });
      return;
    }
    if (!this.dateValid(this.dateStr)) {
      this.getUIContext().getPromptAction().showToast({ message: '日期按 2026-01-31 这样填' });
      return;
    }
    this.busy = true;
    const catId = this.catIndex === 0 ? 0 : this.cats[this.catIndex - 1].id;
    const accId = this.accIndex === 0 ? 0 : this.accs[this.accIndex - 1].id;
    let at = this.parsedAt;
    if (at <= 0) {
      // 账单上没抓到时间，退到当天中午
      at = DBManager.dateMs(this.dateStr.trim()) + 12 * 3600000;
    } else if (DBManager.formatDate(at) !== this.dateStr.trim()) {
      // 用户改了日期：保留账单原来的时分秒，只换日子
      const src = new Date(at);
      at = DBManager.dateMs(this.dateStr.trim())
        + src.getHours() * 3600000 + src.getMinutes() * 60000 + src.getSeconds() * 1000;
    }
    try {
      const ok = await DBManager.addAutoTxn(this.dir, cents, catId, accId,
        this.peerText.trim(), this.noteText.trim(), at,
        this.engine !== '' ? this.engine : '本地规则');
      if (!ok) {
        this.busy = false;
        this.getUIContext().getPromptAction().showToast({ message: '两分钟内记过一笔一样的，没重复记' });
        return;
      }
      this.saved = true;
      if (this.shotKey !== '') {
        await DBManager.markShotUsed(this.shotKey, 1);
      }
      this.getUIContext().getPromptAction().showToast({ message: '已记一笔' });
      setTimeout(() => {
        this.goBack();
      }, 600);
    } catch (err) {
      this.busy = false;
      this.getUIContext().getPromptAction().showToast({ message: `保存失败：${JSON.stringify(err)}` });
    }
  }

  /** 从首页路由进来的返回上一页；从分享 Ability 直接打开的，关掉自己回原应用 */
  goBack(): void {
    const r = this.getUIContext().getRouter();
    const len = Number(r.getLength());
    if (len > 1) {
      r.back();
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.terminateSelf();
    } catch (err) {
      r.back();
    }
  }

  @Builder
  dataLine(label: string, value: string, color: string) {
    Row() {
      Text(label).fontSize(12).fontColor('#9CA3AF').layoutWeight(1)
      Text(value).fontSize(12).fontColor(color)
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
            this.goBack();
          })
        Text('识别账单')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Text('    ').fontSize(15)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10 + this.topInset, bottom: 10 })

      Scroll(this.scroller) {
        Column({ space: 12 }) {
          if (this.message !== '') {
            Text(this.message)
              .fontSize(12)
              .fontColor('#B45309')
              .width('100%')
              .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              .borderRadius(12)
              .backgroundColor('#FFF7E6')
          }

          if (this.needPick) {
            Button('从相册选一张账单截图')
              .width('100%')
              .height(46)
              .fontSize(15)
              .type(ButtonType.Normal)
              .backgroundColor('#2563EB')
              .fontColor(Color.White)
              .borderRadius(12)
              .enabled(!this.busy)
              .onClick(() => {
                this.selectShot();
              })
          }

          // 识别说明
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text('识别结果').fontSize(15).fontWeight(FontWeight.Medium).fontColor('#1F2937').layoutWeight(1)
              if (this.engine !== '') {
                Text(this.engine)
                  .fontSize(11)
                  .fontColor('#12A150')
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(5)
                  .backgroundColor('#E9F7EF')
              }
            }
            .width('100%')
            if (this.hints !== '') {
              Text(this.hints).fontSize(11).fontColor('#9CA3AF').width('100%')
            }
            Text(this.busy && this.rawText === '' ? '正在识别截图…' : '核对一下，改完点「记一笔」')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          // 表单
          Column({ space: 14 }) {
            Row({ space: 8 }) {
              Button('支出')
                .height(30)
                .fontSize(13)
                .padding({ left: 16, right: 16 })
                .backgroundColor(this.dir === Direction.OUT ? '#E5484D' : '#EDEEF0')
                .fontColor(this.dir === Direction.OUT ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.dir = Direction.OUT;
                })
              Button('收入')
                .height(30)
                .fontSize(13)
                .padding({ left: 16, right: 16 })
                .backgroundColor(this.dir === Direction.IN ? '#12A150' : '#EDEEF0')
                .fontColor(this.dir === Direction.IN ? '#FFFFFF' : '#4B5563')
                .onClick(() => {
                  this.dir = Direction.IN;
                })
              Blank()
            }
            .width('100%')

            Row({ space: 6 }) {
              Text('¥').fontSize(22).fontColor('#1F2937')
              TextInput({ text: this.amountText, placeholder: '0.00' })
                .type(InputType.NUMBER_DECIMAL)
                .fontSize(24)
                .fontWeight(FontWeight.Medium)
                .backgroundColor(Color.Transparent)
                .padding(0)
                .height(46)
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.amountText = v;
                })
            }
            .width('100%')
            .border({ width: { bottom: 1 }, color: '#E5E7EB' })

            Row({ space: 10 }) {
              Text('商户').fontSize(13).fontColor('#6B7280').width(40)
              TextInput({ text: this.peerText, placeholder: '没认出来就自己填' })
                .fontSize(14)
                .height(38)
                .backgroundColor('#F5F6F8')
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.peerText = v;
                })
            }
            .width('100%')

            Row({ space: 10 }) {
              Text('日期').fontSize(13).fontColor('#6B7280').width(40)
              Row({ space: 6 }) {
                Text(this.dateStr).fontSize(14).fontColor('#1F2937').layoutWeight(1)
                Text('›').fontSize(16).fontColor('#9CA3AF')
              }
              .height(38)
              .layoutWeight(1)
              .padding({ left: 12, right: 10 })
              .backgroundColor('#F5F6F8')
              .borderRadius(8)
              .onClick(() => {
                this.pickDate();
              })
            }
            .width('100%')

            Row({ space: 10 }) {
              Text('分类').fontSize(13).fontColor('#6B7280').width(40)
              Select(this.catOptions)
                .height(38)
                .font({ size: 14 })
                .optionFont({ size: 14 })
                .selected(this.catIndex)
                .value(this.catIndex === 0 ? '待归类' : this.cats[this.catIndex - 1].name)
                .backgroundColor('#F5F6F8')
                .layoutWeight(1)
                .onSelect((index: number) => {
                  this.catIndex = index;
                })
            }
            .width('100%')

            Row({ space: 10 }) {
              Text('账户').fontSize(13).fontColor('#6B7280').width(40)
              Select(this.accOptions)
                .height(38)
                .font({ size: 14 })
                .optionFont({ size: 14 })
                .selected(this.accIndex)
                .value(this.accIndex === 0 ? '未指定' : this.accs[this.accIndex - 1].name)
                .backgroundColor('#F5F6F8')
                .layoutWeight(1)
                .onSelect((index: number) => {
                  this.accIndex = index;
                })
            }
            .width('100%')

            Row({ space: 10 }) {
              Text('备注').fontSize(13).fontColor('#6B7280').width(40)
              TextInput({ text: this.noteText, placeholder: '可空' })
                .fontSize(14)
                .height(38)
                .backgroundColor('#F5F6F8')
                .layoutWeight(1)
                .onChange((v: string) => {
                  this.noteText = v;
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)
          .alignItems(HorizontalAlign.Start)

          // 原文（可改：认错了改文字再重新识别）
          Column({ space: 6 }) {
            Row() {
              Text('原文').fontSize(13).fontColor('#6B7280').layoutWeight(1)
              Text(this.rawOpen ? '收起' : '展开')
                .fontSize(12)
                .fontColor('#2563EB')
                .onClick(() => {
                  this.rawOpen = !this.rawOpen;
                  // 展开后内容变高，滚到底让原文露出来，不然会被底部按钮压住
                  setTimeout(() => {
                    this.scroller.scrollEdge(Edge.Bottom);
                  }, 120);
                })
            }
            .width('100%')
            TextArea({ text: this.rawText, placeholder: '把账单文字粘到这里' })
              .fontSize(12)
              .fontColor('#6B7280')
              .height(this.rawOpen ? 220 : 92)
              .backgroundColor('#F8F9FA')
              .borderRadius(8)
              .onChange((v: string) => {
                this.rawText = v;
              })
            Text('改完点下面的「重新识别」')
              .fontSize(11)
              .fontColor('#9CA3AF')
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .borderRadius(16)
          .backgroundColor(Color.White)

          Text('识别出来的这笔会按「自动记账」入库，并在账户余额上加减。')
            .fontSize(11)
            .fontColor('#9CA3AF')
            .width('100%')
            .padding({ left: 4, right: 4 })
        }
        .padding({ left: 14, right: 14, bottom: 24 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      Row({ space: 10 }) {
        Button(this.parsing ? '识别中…' : '重新识别')
          .layoutWeight(1)
          .height(46)
          .fontSize(15)
          .type(ButtonType.Normal)
          .backgroundColor('#F3F4F6')
          .fontColor('#4B5563')
          .enabled(!this.parsing && this.rawText.trim() !== '')
          .onClick(() => {
            this.doParse();
          })
        Button(this.busy ? '处理中…' : '记一笔')
          .layoutWeight(2)
          .height(46)
          .fontSize(16)
          .backgroundColor('#2563EB')
          .enabled(!this.busy)
          .onClick(() => {
            this.save();
          })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 8, bottom: 14 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
