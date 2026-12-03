import { pasteboard } from '@kit.BasicServicesKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { image } from '@kit.ImageKit';
import { textRecognition } from '@kit.CoreVisionKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { picker } from '@kit.CoreFileKit';

/**
 * 给首页「记一笔」用的快捷取字：剪贴板 / 相册截图 OCR。
 * 只负责把文字拿到手，解析和填表交给调用方，避免和识别页重复维护一套逻辑。
 */
export class QuickCapture {
  /** 剪贴板里的文字；没有就返回空串 */
  static async readClipboard(): Promise<string> {
    try {
      const sys = pasteboard.getSystemPasteboard();
      const has = await sys.hasData();
      if (!has) {
        return '';
      }
      const data = await sys.getData();
      const text = data.getPrimaryText();
      if (text === undefined || text === null) {
        return '';
      }
      return text;
    } catch (err) {
      return '';
    }
  }

  /** 让用户挑一张图再本地 OCR；取消或读不出文字都返回空串 */
  static async pickAndOcr(): Promise<string> {
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = 1;
      const picker = new photoAccessHelper.PhotoViewPicker();
      const res = await picker.select(options);
      if (res.photoUris === undefined || res.photoUris.length === 0) {
        return '';
      }
      return await QuickCapture.ocr(res.photoUris[0]);
    } catch (err) {
      return '';
    }
  }

  /** 从「文件」里挑一张图（下载目录、微信保存的截图常在这里）再本地 OCR */
  static async pickFileAndOcr(): Promise<string> {
    try {
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const filters: string[] = ['图片|.jpg,.jpeg,.png,.webp'];
      opts.fileSuffixFilters = filters;
      const pick = new picker.DocumentViewPicker();
      const uris = await pick.select(opts);
      if (uris === undefined || uris.length === 0) {
        return '';
      }
      return await QuickCapture.ocr(uris[0]);
    } catch (err) {
      return '';
    }
  }

  /** 本地 OCR（离线） */
  static async ocr(uri: string): Promise<string> {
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
}
