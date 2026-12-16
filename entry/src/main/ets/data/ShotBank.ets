import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { DBManager } from './DBManager';

export const PREF_FAST_BOOK: string = 'fast_book';

/** 一张候选截图 */
export interface ShotRef {
  key: string;
  uri: string;
  at: number;
}

/**
 * 极速记账的取图。
 *
 * 想「静默读相册里最近的截图」要用 ohos.permission.READ_IMAGEVIDEO，那是受限权限，
 * 必须配带 ACL 的正式 profile，自签名装不上（真机报 9568289 grant request permissions
 * failed），所以这里走系统相册多选：免权限，一次框多张，框完统一认。
 */
export class ShotBank {
  /** 弹系统相册，一次框住要认的那几张截图（最多 limit 张） */
  static async pickShots(limit: number): Promise<ShotRef[]> {
    const out: ShotRef[] = [];
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = limit;
      const picker = new photoAccessHelper.PhotoViewPicker();
      // 系统选择器被取消时偶尔不回调，加个超时兜底，免得调用方一直等
      const picked = await Promise.race<photoAccessHelper.PhotoSelectResult | null>([
        picker.select(options),
        ShotBank.later(60000)
      ]);
      if (picked === null || picked.photoUris === undefined || picked.photoUris.length === 0) {
        return out;
      }
      const now = Date.now();
      for (let i = 0; i < picked.photoUris.length; i++) {
        const uri = picked.photoUris[i];
        out.push({ key: uri, uri: uri, at: now });
      }
    } catch (err) {
      return out;
    }
    return out;
  }

  private static later(ms: number): Promise<null> {
    return new Promise<null>((resolve: (v: null) => void) => {
      setTimeout(() => {
        resolve(null);
      }, ms);
    });
  }

  /** 开关状态存在 pref 里，进 App 保持上次的样子 */
  static async isFastOn(): Promise<boolean> {
    const v = await DBManager.getPref(PREF_FAST_BOOK);
    return v === '1';
  }

  static async setFastOn(on: boolean): Promise<void> {
    await DBManager.setPref(PREF_FAST_BOOK, on ? '1' : '0');
  }
}
