import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { PocLog } from '../PocLog';
import { pocEncodeUtf8 } from '../PocText';
import { POC_CLIPBOARD_MAX_BYTES } from './PocClipboardRules';

/**
 * 自身 setData 后的 update 回调抑制窗：suppressing 标志覆盖写入全程，
 * 时间窗再兜住写入完成后迟到的系统回调（防写回触发再监听）。
 */
export const POC_CLIPBOARD_SUPPRESS_WINDOW_MS = 500;
const POC_CLIPBOARD_DEMO_IMAGE_SIDE = 64;

export interface PocClipboardTextResult {
  ok: boolean;
  text: string;
  byteLength: number;
  rejectReason: string;
}

export interface PocClipboardImageResult {
  ok: boolean;
  width: number;
  height: number;
  rejectReason: string;
}

/**
 * 剪贴板服务（前台会话级，BasicServicesKit pasteboard）：
 * - 写：createData(TEXT_PLAIN/PIXELMAP) → getSystemPasteboard().setData，
 *   全程 suppressing 标志 + 500ms 时间窗抑制自身写回触发的 update 回调；
 * - 读：仅前台用户可见「粘贴导入」触发（读前置 userTriggeredRead 标记），
 *   getData → getRecord(0) 按 mimeType 分流 toPlainText()/pixelMap；
 * - 64MB 预检：超限拒导 + PocLog（文本按 UTF-8 字节数计）。
 * 授权弹窗形态/后台读限制运行时实测后置。
 */
export class PocClipboard {
  private suppressing: boolean = false;
  private suppressUntilMs: number = 0;
  private updateListener: (() => void) | null = null;
  private userTriggeredRead: boolean = false;

  /**
   * 挂 update 监听：外部变更只打点提示（读取一律走用户触发粘贴导入），
   * 自身写回命中抑制门则跳过。
   */
  startWatching(): void {
    if (this.updateListener !== null) {
      PocLog.append('clipboard', 'update 监听已在册，重复启动被拒');
      return;
    }
    const listener: () => void = (): void => {
      if (this.suppressing || Date.now() < this.suppressUntilMs) {
        PocLog.append('clipboard', 'update 回调命中抑制门，跳过（自身写回）');
        return;
      }
      PocLog.append('clipboard', '外部剪贴板更新（前台粘贴导入可读取）');
    };
    this.updateListener = listener;
    pasteboard.getSystemPasteboard().on('update', listener);
    PocLog.append('clipboard', 'update 监听已挂（抑制窗 500ms）');
  }

  stopWatching(): void {
    const listener: (() => void) | null = this.updateListener;
    if (listener === null) {
      return;
    }
    pasteboard.getSystemPasteboard().off('update', listener);
    this.updateListener = null;
    PocLog.append('clipboard', 'update 监听已清理');
  }

  isWatching(): boolean {
    return this.updateListener !== null;
  }

  /**
   * 写文本：UTF-8 字节数 64MB 预检 → 抑制门内 setData。
   */
  async writeText(text: string): Promise<void> {
    const byteLength: number = pocEncodeUtf8(text).byteLength;
    if (byteLength > POC_CLIPBOARD_MAX_BYTES) {
      PocLog.append('clipboard', `写文本拒收：${byteLength} 字节超 64MB 上限`);
      throw new Error(`剪贴板文本超 64MB 上限（${byteLength} 字节）`);
    }
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    await this.setDataSuppressed(data);
    PocLog.append('clipboard', `写文本完成 ${byteLength} 字节`);
  }

  /**
   * 写图片：PoC 用 createPixelMap 纯色小图（64x64 RGBA_8888），
   * 抑制门内 setData，落定后 release 释放像素内存。
   */
  async writeDemoImage(): Promise<void> {
    const side: number = POC_CLIPBOARD_DEMO_IMAGE_SIDE;
    const buffer: ArrayBuffer = new ArrayBuffer(side * side * 4);
    const view: Uint8Array = new Uint8Array(buffer);
    for (let i = 0; i < view.length; i += 4) {
      view[i] = 0x33;
      view[i + 1] = 0x66;
      view[i + 2] = 0x99;
      view[i + 3] = 0xff;
    }
    if (buffer.byteLength > POC_CLIPBOARD_MAX_BYTES) {
      PocLog.append('clipboard', `写图片拒收：${buffer.byteLength} 字节超 64MB 上限`);
      throw new Error(`剪贴板图片超 64MB 上限（${buffer.byteLength} 字节）`);
    }
    const options: image.InitializationOptions = {
      size: { width: side, height: side },
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: true
    };
    const pixelMap: image.PixelMap = await image.createPixelMap(buffer, options);
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pixelMap);
    await this.setDataSuppressed(data);
    await pixelMap.release();
    PocLog.append('clipboard', `写图片完成 ${side}x${side} 纯色 RGBA_8888`);
  }

  /**
   * 粘贴导入文本（前台用户触发）：读前置标记 → getData → 首记录
   * mime 校验 → toPlainText → UTF-8 字节数 64MB 预检。
   */
  async readTextByUser(): Promise<PocClipboardTextResult> {
    this.userTriggeredRead = true;
    PocLog.append('clipboard', '用户触发粘贴导入（文本）');
    const data: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
    if (data.getRecordCount() <= 0) {
      return { ok: false, text: '', byteLength: 0, rejectReason: '剪贴板无记录' };
    }
    const record: pasteboard.PasteDataRecord = data.getRecord(0);
    if (record.mimeType !== pasteboard.MIMETYPE_TEXT_PLAIN) {
      return { ok: false, text: '', byteLength: 0, rejectReason: `首记录 mime=${record.mimeType} 非文本` };
    }
    const text: string = record.toPlainText();
    const byteLength: number = pocEncodeUtf8(text).byteLength;
    if (byteLength > POC_CLIPBOARD_MAX_BYTES) {
      PocLog.append('clipboard', `粘贴导入文本拒收：${byteLength} 字节超 64MB 上限`);
      return { ok: false, text: '', byteLength: byteLength, rejectReason: '超 64MB 上限' };
    }
    PocLog.append('clipboard', `粘贴导入文本 ${byteLength} 字节`);
    return { ok: true, text: text, byteLength: byteLength, rejectReason: '' };
  }

  /**
   * 粘贴导入图片（前台用户触发）：读前置标记 → getData → 首记录
   * mime 校验 → pixelMap → getImageInfo 取尺寸（像素内存 64MB 预检）。
   */
  async readImageByUser(): Promise<PocClipboardImageResult> {
    this.userTriggeredRead = true;
    PocLog.append('clipboard', '用户触发粘贴导入（图片）');
    const data: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
    if (data.getRecordCount() <= 0) {
      return { ok: false, width: 0, height: 0, rejectReason: '剪贴板无记录' };
    }
    const record: pasteboard.PasteDataRecord = data.getRecord(0);
    if (record.mimeType !== pasteboard.MIMETYPE_PIXELMAP) {
      return { ok: false, width: 0, height: 0, rejectReason: `首记录 mime=${record.mimeType} 非图片` };
    }
    const pixelMap: image.PixelMap = record.pixelMap;
    const info: image.ImageInfo = await pixelMap.getImageInfo();
    const pixelBytes: number = info.size.width * info.size.height * 4;
    if (pixelBytes > POC_CLIPBOARD_MAX_BYTES) {
      PocLog.append('clipboard', `粘贴导入图片拒收：像素 ${pixelBytes} 字节超 64MB 上限`);
      return { ok: false, width: info.size.width, height: info.size.height, rejectReason: '像素超 64MB 上限' };
    }
    PocLog.append('clipboard', `粘贴导入图片 ${info.size.width}x${info.size.height}`);
    return { ok: true, width: info.size.width, height: info.size.height, rejectReason: '' };
  }

  /**
   * 最近一次读取是否用户触发（前台可见按钮路径置位；供会话层审计）。
   */
  isUserTriggeredRead(): boolean {
    return this.userTriggeredRead;
  }

  /**
   * 抑制门：suppressing 覆盖 setData 全程，时间窗兜住完成后迟到的
   * update 回调；异常按统一口径重抛 Error。
   */
  private async setDataSuppressed(data: pasteboard.PasteData): Promise<void> {
    this.suppressing = true;
    this.suppressUntilMs = Date.now() + POC_CLIPBOARD_SUPPRESS_WINDOW_MS;
    try {
      await pasteboard.getSystemPasteboard().setData(data);
    } catch (err) {
      throw new Error((err as Error).message);
    } finally {
      this.suppressing = false;
    }
  }
}
