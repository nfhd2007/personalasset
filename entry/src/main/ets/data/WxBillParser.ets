import { ParsedTxn, TxnSource } from './Models';
import { TextUtil } from './TextUtil';

/**
 * 微信支付账单解析器（输入是 XlsxReader 拆出的二维单元格）。
 * 真实形态：前 18 行说明，第 19 行表头，11 列：
 * 交易时间/交易类型/交易对方/商品/收·支/金额(元)/支付方式/当前状态/交易单号/商户单号/备注
 *
 * 关键：收/支 为「/」的是中性交易（零钱通存取、提现、充值），
 * 共 59 笔 11,160 元，不识别会虚增一万多。
 */
export class WxBillParser {
  static parse(rows: string[][]): ParsedTxn[] {
    const list: ParsedTxn[] = [];
    let header: string[] = [];
    let headerIndex = -1;
    for (let i = 0; i < rows.length; i++) {
      const cells = rows[i];
      if (cells.length < 6) {
        continue;
      }
      let hasTime = false;
      let hasType = false;
      for (let j = 0; j < cells.length; j++) {
        const c = TextUtil.clean(cells[j]);
        if (c.indexOf('交易时间') >= 0) {
          hasTime = true;
        }
        if (c.indexOf('交易类型') >= 0) {
          hasType = true;
        }
      }
      if (hasTime && hasType) {
        header = cells;
        headerIndex = i;
        break;
      }
    }
    if (headerIndex < 0) {
      return list;
    }

    const iTime = WxBillParser.findCol(header, '交易时间');
    const iType = WxBillParser.findCol(header, '交易类型');
    const iPeer = WxBillParser.findCol(header, '交易对方');
    const iGoods = WxBillParser.findCol(header, '商品');
    const iInOut = WxBillParser.findCol(header, '收/支');
    const iAmount = WxBillParser.findCol(header, '金额');
    const iChannel = WxBillParser.findCol(header, '支付方式');
    const iStatus = WxBillParser.findCol(header, '当前状态');
    const iOrder = WxBillParser.findCol(header, '交易单号');
    const iMerchant = WxBillParser.findCol(header, '商户单号');
    const iNote = WxBillParser.findCol(header, '备注');

    for (let i = headerIndex + 1; i < rows.length; i++) {
      const cells = rows[i];
      if (cells.length < 5) {
        continue;
      }
      const timeText = WxBillParser.at(cells, iTime).trim();
      // 微信导出的交易时间大多是 Excel 序列号，偶尔会是文本，两种都兼容
      let occurredAt = 0;
      if (timeText.indexOf('-') > 0) {
        occurredAt = TextUtil.parseDateTime(timeText);
      } else {
        occurredAt = TextUtil.parseExcelSerial(timeText);
      }
      if (occurredAt === 0) {
        continue;
      }

      const inOut = WxBillParser.at(cells, iInOut).trim();
      let direction = 'NEUTRAL';
      if (inOut === '/' || inOut === '') {
        direction = 'NEUTRAL';
      } else if (inOut.indexOf('支出') >= 0) {
        direction = 'OUT';
      } else if (inOut.indexOf('收入') >= 0) {
        direction = 'IN';
      }

      const wxType = TextUtil.clean(WxBillParser.at(cells, iType));
      const txn: ParsedTxn = {
        occurredAt: occurredAt,
        direction: direction,
        amountCents: TextUtil.parseMoneyToCents(WxBillParser.at(cells, iAmount)),
        discountCents: 0,
        peer: TextUtil.clean(WxBillParser.at(cells, iPeer)),
        desc: TextUtil.clean(WxBillParser.at(cells, iGoods)),
        source: TxnSource.WECHAT,
        orderNo: TextUtil.clean(WxBillParser.at(cells, iOrder)),
        merchantNo: TextUtil.clean(WxBillParser.at(cells, iMerchant)),
        statusRaw: TextUtil.clean(WxBillParser.at(cells, iStatus)),
        channelRaw: TextUtil.clean(WxBillParser.at(cells, iChannel)),
        note: TextUtil.clean(WxBillParser.at(cells, iNote)),
        wxType: wxType
      };
      list.push(txn);
    }
    return list;
  }

  private static at(cells: string[], index: number): string {
    if (index < 0 || index >= cells.length) {
      return '';
    }
    return cells[index];
  }

  private static findCol(header: string[], name: string): number {
    for (let i = 0; i < header.length; i++) {
      if (TextUtil.clean(header[i]).indexOf(name) >= 0) {
        return i;
      }
    }
    return -1;
  }
}
