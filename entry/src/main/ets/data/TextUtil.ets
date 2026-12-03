/**
 * 纯文本工具：CSV 拆行、日期解析、金额解析、HTML 实体还原。
 * 不依赖任何 UI，方便单测。
 */
export class TextUtil {
  /** 拆一行 CSV，支持双引号包裹与字段内逗号、转义双引号 */
  static splitLine(line: string): string[] {
    const out: string[] = [];
    let cur = '';
    let inQuote = false;
    for (let i = 0; i < line.length; i++) {
      const ch = line.charAt(i);
      if (inQuote) {
        if (ch === '"') {
          if (i + 1 < line.length && line.charAt(i + 1) === '"') {
            cur += '"';
            i++;
          } else {
            inQuote = false;
          }
        } else {
          cur += ch;
        }
      } else {
        if (ch === '"') {
          inQuote = true;
        } else if (ch === ',') {
          out.push(cur);
          cur = '';
        } else {
          cur += ch;
        }
      }
    }
    out.push(cur);
    return out;
  }

  /** "2026-08-29 12:03:44" 或 "2026/8/29 12:03" → 毫秒时间戳 */
  static parseDateTime(text: string): number {
    const t = text.trim().replace(/\//g, '-');
    const parts = t.split(' ');
    if (parts.length === 0 || parts[0] === '') {
      return 0;
    }
    const d = parts[0].split('-');
    if (d.length < 3) {
      return 0;
    }
    const y = Number.parseInt(d[0], 10);
    const mo = Number.parseInt(d[1], 10);
    const da = Number.parseInt(d[2], 10);
    let hh = 0;
    let mi = 0;
    let ss = 0;
    if (parts.length > 1) {
      const ts = parts[1].split(':');
      if (ts.length > 0) {
        hh = Number.parseInt(ts[0], 10);
      }
      if (ts.length > 1) {
        mi = Number.parseInt(ts[1], 10);
      }
      if (ts.length > 2) {
        ss = Number.parseInt(ts[2], 10);
      }
    }
    if (Number.isNaN(y) || Number.isNaN(mo) || Number.isNaN(da)) {
      return 0;
    }
    return new Date(y, mo - 1, da, hh, mi, ss).getTime();
  }

  /** "¥1,234.50" / "1,234.50" / "-12.00" → 分（整数） */
  static parseMoneyToCents(text: string): number {
    let s = text.trim();
    s = s.replace(/[¥￥,，\s]/g, '');
    s = s.replace(/元/g, '');
    if (s === '' || s === '/') {
      return 0;
    }
    const v = Number.parseFloat(s);
    if (Number.isNaN(v)) {
      return 0;
    }
    return Math.round(v * 100);
  }

  /**
   * 微信导出的 xlsx 里，交易时间是 Excel 序列号（如 46354.7868 = 2026-11-29 18:53），
   * 不是文本。这里按 1899-12-30 起算 + 账单本身标注 UTC+8 换算成毫秒时间戳。
   */
  static parseExcelSerial(text: string): number {
    const v = Number.parseFloat(text.trim());
    if (Number.isNaN(v) || v < 20000 || v > 80000) {
      return 0;
    }
    const naive = Math.round(v * 86400000);
    const epoch = naive - 25569 * 86400000;
    return epoch - 8 * 3600000;
  }

  /** 还原 XML / HTML 实体 */  static unescape(text: string): string {
    let s = text;
    s = s.replace(/&lt;/g, '<');
    s = s.replace(/&gt;/g, '>');
    s = s.replace(/&quot;/g, '"');
    s = s.replace(/&apos;/g, "'");
    s = s.replace(/&amp;/g, '&');
    return s;
  }

  /** 去掉字段首尾空白与 Excel 的引导单引号 */
  static clean(text: string): string {
    let s = text.trim();
    s = s.replace(/\t/g, '');
    if (s.length > 0 && s.charAt(0) === "'") {
      s = s.substring(1);
    }
    return s;
  }
}
