import { zlib } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { TextUtil } from './TextUtil';

/**
 * 极简 xlsx 读取器：只做「解压 + 读第一张表 + 拆单元格」，
 * 不追求兼容所有 Excel 特性，够读账单即可。
 */
export class XlsxReader {
  /**
   * @param xlsxPath 已复制到应用沙箱、扩展名为 .zip 的文件
   * @param outDir 解压目录（会先确保存在）
   */
  static async readFirstSheet(xlsxPath: string, outDir: string): Promise<string[][]> {
    if (!fs.accessSync(outDir)) {
      fs.mkdirSync(outDir, true);
    }
    await zlib.decompressFile(xlsxPath, outDir);

    const sharedPath = `${outDir}/xl/sharedStrings.xml`;
    const sheetPath = `${outDir}/xl/worksheets/sheet1.xml`;
    let shared: string[] = [];
    if (fs.accessSync(sharedPath)) {
      shared = XlsxReader.parseSharedStrings(fs.readTextSync(sharedPath));
    }
    if (!fs.accessSync(sheetPath)) {
      return [];
    }
    const sheetXml = fs.readTextSync(sheetPath);
    return XlsxReader.parseSheet(sheetXml, shared);
  }

  private static parseSharedStrings(xml: string): string[] {
    const out: string[] = [];
    const re = /<si[^>]*>([\s\S]*?)<\/si>/g;
    let m: RegExpExecArray | null = re.exec(xml);
    while (m !== null) {
      out.push(XlsxReader.joinTextRuns(m[1]));
      m = re.exec(xml);
    }
    return out;
  }

  private static joinTextRuns(xml: string): string {
    let s = '';
    const re = /<t[^>]*>([\s\S]*?)<\/t>/g;
    let m: RegExpExecArray | null = re.exec(xml);
    while (m !== null) {
      s += TextUtil.unescape(m[1]);
      m = re.exec(xml);
    }
    return s;
  }

  private static parseSheet(xml: string, shared: string[]): string[][] {
    const rows: string[][] = [];
    const re = /<row[^>]*>([\s\S]*?)<\/row>/g;
    let m: RegExpExecArray | null = re.exec(xml);
    while (m !== null) {
      rows.push(XlsxReader.parseRow(m[1], shared));
      m = re.exec(xml);
    }
    return rows;
  }

  private static parseRow(rowXml: string, shared: string[]): string[] {
    const cells: string[] = [];
    let pos = 0;
    while (true) {
      const start = rowXml.indexOf('<c ', pos);
      if (start < 0) {
        break;
      }
      const tagEnd = rowXml.indexOf('>', start);
      if (tagEnd < 0) {
        break;
      }
      const selfClose = rowXml.charAt(tagEnd - 1) === '/';
      const attrs = rowXml.substring(start + 3, selfClose ? tagEnd - 1 : tagEnd);
      let content = '';
      let next = tagEnd + 1;
      if (!selfClose) {
        const close = rowXml.indexOf('</c>', tagEnd);
        if (close < 0) {
          break;
        }
        content = rowXml.substring(tagEnd + 1, close);
        next = close + 4;
      }
      const colRef = XlsxReader.attr(attrs, 'r');
      if (colRef === '') {
        pos = next;
        continue;
      }
      const col = XlsxReader.colIndex(colRef);
      const value = XlsxReader.cellValue(content, XlsxReader.attr(attrs, 't'), shared);
      while (cells.length < col) {
        cells.push('');
      }
      if (cells.length === col) {
        cells.push(value);
      } else {
        cells[col] = value;
      }
      pos = next;
    }
    return cells;
  }

  private static cellValue(content: string, type: string, shared: string[]): string {
    if (type === 's') {
      const idx = XlsxReader.tagText(content, 'v');
      const n = Number.parseInt(idx, 10);
      if (!Number.isNaN(n) && n >= 0 && n < shared.length) {
        return shared[n];
      }
      return '';
    }
    if (type === 'inlineStr') {
      return XlsxReader.joinTextRuns(content);
    }
    return XlsxReader.tagText(content, 'v');
  }

  private static tagText(content: string, tag: string): string {
    const openTag = `<${tag}>`;
    const closeTag = `</${tag}>`;
    const s = content.indexOf(openTag);
    if (s >= 0) {
      const e = content.indexOf(closeTag, s);
      if (e > s) {
        return TextUtil.unescape(content.substring(s + openTag.length, e));
      }
    }
    const s2 = content.indexOf(`<${tag} `);
    if (s2 >= 0) {
      const e2 = content.indexOf(closeTag, s2);
      if (e2 > s2) {
        const vStart = content.indexOf('>', s2);
        if (vStart > 0 && vStart < e2) {
          return TextUtil.unescape(content.substring(vStart + 1, e2));
        }
      }
    }
    return '';
  }

  private static attr(attrs: string, name: string): string {
    let key = ` ${name}="`;
    let i = attrs.indexOf(key);
    if (i < 0 && attrs.indexOf(`${name}="`) === 0) {
      i = 0;
      key = `${name}="`;
    }
    if (i < 0) {
      return '';
    }
    const s = i + key.length;
    const e = attrs.indexOf('"', s);
    if (e < 0) {
      return '';
    }
    return attrs.substring(s, e);
  }

  /** "AB12" → 27（从 0 开始） */
  private static colIndex(ref: string): number {
    let n = 0;
    for (let i = 0; i < ref.length; i++) {
      const ch = ref.charAt(i);
      const code = ch.charCodeAt(0);
      if (code >= 65 && code <= 90) {
        n = n * 26 + (code - 64);
      } else {
        break;
      }
    }
    return n - 1;
  }
}
