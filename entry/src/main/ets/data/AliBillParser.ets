import { ParsedTxn, TxnSource } from './Models';
import { TextUtil } from './TextUtil';

/**
 * 支付宝账单 CSV 解析器。
 * 已知形态：前 20 多行是说明文字，真正的表头以「交易时间」开头；GB18030 编码（调用方负责解码）；
 * 末尾多一个空列；两个单号字段尾部带 \t。
 *
 * 饼图结论：交易分类字段不可用（195 笔里 182 笔都被标成「教育培训」），
 * 所以这里只搬运原始字段，分类交给规则引擎。
 */
export class AliBillParser {
  static parse(text: string): ParsedTxn[] {
    const lines = text.split(/\r?\n/);
    const rows: string[][] = [];
    for (let i = 0; i < lines.length; i++) {
      rows.push(TextUtil.splitLine(lines[i]));
    }
    return AliBillParser.parseRows(rows);
  }

  /**
   * 表格版入口：xlsx 直接给 rows。
   * 支付宝网页/云盘那份的「csv」其实常是 WPS 另存的 xlsx，日期列是 Excel 序列号，
   * 所以这里两种日期形态都要认。
   */
  static parseRows(rows: string[][]): ParsedTxn[] {
    const list: ParsedTxn[] = [];

    let header: string[] = [];
    let headerIndex = -1;
    for (let i = 0; i < rows.length; i++) {
      const cols = rows[i];
      if (cols.length < 8) {
        continue;
      }
      const c0 = TextUtil.clean(cols[0]);
      const c1 = TextUtil.clean(cols[1]);
      if (c0.indexOf('交易时间') >= 0 && c1.indexOf('交易分类') >= 0) {
        header = cols;
        headerIndex = i;
        break;
      }
    }
    if (headerIndex < 0) {
      return list;
    }

    const iTime = AliBillParser.findCol(header, '交易时间');
    const iPeer = AliBillParser.findCol(header, '交易对方');
    const iDesc = AliBillParser.findCol(header, '商品说明');
    const iInOut = AliBillParser.findCol(header, '收/支');
    const iAmount = AliBillParser.findCol(header, '金额');
    const iChannel = AliBillParser.findCol(header, '收/付款方式');
    const iStatus = AliBillParser.findCol(header, '交易状态');
    const iOrder = AliBillParser.findCol(header, '交易订单号');
    const iMerchant = AliBillParser.findCol(header, '商家订单号');
    const iNote = AliBillParser.findCol(header, '备注');

    for (let i = headerIndex + 1; i < rows.length; i++) {
      const cols = rows[i];
      let chars = 0;
      for (let k = 0; k < cols.length; k++) {
        chars += cols[k].length;
      }
      if (chars === 0 || cols.length < 6) {
        continue;
      }

      const timeText = AliBillParser.at(cols, iTime);
      let occurredAt = 0;
      if (AliBillParser.looksLikeDate(timeText)) {
        occurredAt = TextUtil.parseDateTime(timeText);
      } else {
        occurredAt = TextUtil.parseExcelSerial(timeText);
      }
      if (occurredAt === 0) {
        continue;
      }

      const inOut = AliBillParser.at(cols, iInOut);
      let direction = 'NEUTRAL';
      if (inOut.indexOf('支出') >= 0) {
        direction = 'OUT';
      } else if (inOut.indexOf('收入') >= 0) {
        direction = 'IN';
      }

      const amountCents = TextUtil.parseMoneyToCents(AliBillParser.at(cols, iAmount));
      const txn: ParsedTxn = {
        occurredAt: occurredAt,
        direction: direction,
        amountCents: amountCents,
        discountCents: AliBillParser.discountOf(AliBillParser.at(cols, iChannel), amountCents),
        peer: TextUtil.clean(AliBillParser.at(cols, iPeer)),
        desc: TextUtil.clean(AliBillParser.at(cols, iDesc)),
        source: TxnSource.ALIPAY,
        orderNo: TextUtil.clean(AliBillParser.at(cols, iOrder)),
        merchantNo: TextUtil.clean(AliBillParser.at(cols, iMerchant)),
        statusRaw: TextUtil.clean(AliBillParser.at(cols, iStatus)),
        channelRaw: TextUtil.clean(AliBillParser.at(cols, iChannel)),
        note: TextUtil.clean(AliBillParser.at(cols, iNote)),
        wxType: ''
      };
      if (direction === 'NEUTRAL' || amountCents === 0) {
        txn.discountCents = 0;
      }
      list.push(txn);
    }
    return list;
  }

  private static at(cols: string[], index: number): string {
    if (index < 0 || index >= cols.length) {
      return '';
    }
    return cols[index];
  }

  private static findCol(header: string[], name: string): number {
    for (let i = 0; i < header.length; i++) {
      if (TextUtil.clean(header[i]).indexOf(name) >= 0) {
        return i;
      }
    }
    return -1;
  }

  private static looksLikeDate(text: string): boolean {
    const s = text.trim();
    return s.length >= 8 && s.indexOf('-') > 0 && s.indexOf(':') > 0;
  }

  /**
   * 支付方式里出现「红包 / 立减 / 优惠 / 体验金」时，这部分是抵扣而非真实付出。
   * 账单本身不写抵扣金额，这里只做标记：金额仍是实付，抵扣记为 0。
   */
  private static discountOf(channel: string, amountCents: number): number {
    if (amountCents <= 0) {
      return 0;
    }
    return 0;
  }
}
