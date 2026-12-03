import { Want } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;

/**
 * 分享进来的账单暂存区。
 *
 * 别的应用把文字/截图分享给本 App 时，Ability 先拿到 want，
 * 这时页面还没建好，所以先塞在这里；识别页起来后再取走。
 */
export interface IncomingShare {
  text: string;
  imageUri: string;
  at: number;
}

export class ShareInbox {
  private static pending: IncomingShare | null = null;
  /** 桌面卡片/快捷方式点进来时置位：直接开识别页，自己去读剪贴板 */
  private static autoRequest: boolean = false;

  static requestAuto(): void {
    ShareInbox.autoRequest = true;
  }

  static takeAuto(): boolean {
    const v = ShareInbox.autoRequest;
    ShareInbox.autoRequest = false;
    return v;
  }

  static push(text: string, imageUri: string): void {
    ShareInbox.pending = {
      text: text,
      imageUri: imageUri,
      at: Date.now()
    };
  }

  /** 取走并清空，避免同一份数据被反复跳转 */
  static take(): IncomingShare | null {
    const cur = ShareInbox.pending;
    ShareInbox.pending = null;
    return cur;
  }

  static peek(): IncomingShare | null {
    return ShareInbox.pending;
  }

  /**
   * 解析分享数据并塞进暂存区。
   * 鸿蒙不允许三方应用读屏，所以「别的应用里一键认出账单」只能靠把内容分享过来：
   * 文字直接收，图片留给识别页做本地 OCR。
   */
  static async capture(want: Want): Promise<void> {
    if (want === undefined || want === null) {
      return;
    }
    const action = want.action;
    if (action === undefined || action === null) {
      return;
    }
    if (action.indexOf('sendData') < 0 && action.indexOf('viewData') < 0) {
      return;
    }
    let text = '';
    let image = '';
    try {
      const shared = await systemShare.getSharedData(want);
      const records = shared.getRecords();
      for (let i = 0; i < records.length; i++) {
        const r = records[i];
        const content = r.content;
        const uri = r.uri;
        if (content !== undefined && content !== '') {
          text += content + '\n';
          continue;
        }
        if (uri === undefined || uri === '') {
          continue;
        }
        const utd = r.utd !== undefined ? r.utd : '';
        if (utd.indexOf('image') >= 0 || /\.(jpe?g|png|webp|bmp|heic)$/i.test(uri)) {
          image = uri;
        } else if (utd.indexOf('plain-text') >= 0 || /\.txt$/i.test(uri)) {
          text += ShareInbox.readTextUri(uri) + '\n';
        } else {
          image = uri;
        }
      }
    } catch (err) {
      const e = err as Error;
      hilog.error(DOMAIN, 'testTag', 'parse share failed: %{public}s', e.message);
    }
    // 有的来源只往 want 里放 uri、不带 share records（或 records 解析失败），这里补一手
    if (text.trim() === '' && image === '') {
      const wUri = want.uri;
      if (wUri !== undefined && wUri !== '') {
        const wType = want.type !== undefined ? want.type : '';
        if (wType.indexOf('image') >= 0 || /\.(jpe?g|png|webp|bmp|heic)$/i.test(wUri)) {
          image = wUri;
        } else if (wType.indexOf('text') >= 0 || /\.txt$/i.test(wUri)) {
          text = ShareInbox.readTextUri(wUri);
        }
      }
    }
    if (text.trim() !== '' || image !== '') {
      ShareInbox.push(text.trim(), image);
    }
  }

  /** 读 text/plain 一类的分享文件，上限 200KB */
  private static readTextUri(uri: string): string {
    try {
      const path = uri.startsWith('file://') ? uri.substring(7) : uri;
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(path);
      const buf = new ArrayBuffer(stat.size > 1024 * 200 ? 1024 * 200 : stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file);
      const decoder = util.TextDecoder.create('utf-8');
      return decoder.decodeToString(new Uint8Array(buf));
    } catch (err) {
      return '';
    }
  }
}
