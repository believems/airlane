/**
 * 剪贴板设备壳（netstack，PocClipboard 转正）：pasteboard 读写 + 图片 PNG
 * 打包落盘。读取仅经用户可见粘贴导入交互（D1 甲——readTextByUser/
 * importImageToPngFile，零静默后台读）；写回由 runtime ClipboardSyncCoordinator
 * 包调用（抑制门/去重门在 runtime，本件不做抑制簿记——单一职责）。
 * onUpdate 挂载系统 update 回调，装配侧路由仅承载抑制记账（吞自身写回
 * 迟到回调；外部更新零读取零动作）。64MB 预检：文本按 UTF-8 字节数、
 * 图片按像素字节数（RGBA_8888 每像素 4 字节）。
 * 设备壳（pasteboard/image kit）host 不测，判定与编排纯函数已钉死。
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ClipboardFace, ClipboardTextImport, ClipboardImageImport } from '../runtime/ClipboardSync';
import { CLIPBOARD_MAX_BYTES } from '../runtime/ClipboardRules';
import { encodeUtf8 } from '../core/Text';

const PNG_FORMAT = 'image/png';
const PACK_QUALITY = 100;
const CLIPBOARD_IMAGE_NAME = 'clipboard.png';
const BYTES_PER_PIXEL = 4;

export class ClipboardPort implements ClipboardFace {
  private log: (line: string) => void;
  private updateListener: (() => void) | null = null;

  constructor(log: (line: string) => void) {
    this.log = log;
  }

  /**
   * 粘贴导入文本（用户可见交互）：getData→首记录 mime 校验→toPlainText→
   * UTF-8 字节数 64MB 预检（超限拒导如实返 byteLength）。
   */
  async readTextByUser(): Promise<ClipboardTextImport> {
    try {
      const data: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
      if (data.getRecordCount() <= 0) {
        const empty: ClipboardTextImport = { ok: false, text: '', byteLength: 0, rejectReason: 'clipboard_empty' };
        return empty;
      }
      const record: pasteboard.PasteDataRecord = data.getRecord(0);
      if (record.mimeType !== pasteboard.MIMETYPE_TEXT_PLAIN) {
        const mismatch: ClipboardTextImport = { ok: false, text: '', byteLength: 0, rejectReason: 'mime_mismatch' };
        return mismatch;
      }
      const text: string = record.toPlainText();
      const byteLength: number = encodeUtf8(text).byteLength;
      if (byteLength > CLIPBOARD_MAX_BYTES) {
        this.log(`粘贴导入文本拒收：${byteLength} 字节超 64MB 上限`);
        const oversize: ClipboardTextImport = { ok: false, text: '', byteLength: byteLength, rejectReason: 'oversize' };
        return oversize;
      }
      const imported: ClipboardTextImport = { ok: true, text: text, byteLength: byteLength, rejectReason: '' };
      return imported;
    } catch (err) {
      const failed: ClipboardTextImport = {
        ok: false, text: '', byteLength: 0, rejectReason: (err as Error).message
      };
      return failed;
    }
  }

  /**
   * 粘贴导入图片（用户可见交互）：getData→pixelMap→getImageInfo 像素字节
   * 64MB 预检→PNG 打包→写 <dir>/clipboard.png（发向出站数据源落临时文件），
   * 返回 path/size/width/height；pixelMap/packer 用毕即释放。
   */
  async importImageToPngFile(dir: string): Promise<ClipboardImageImport> {
    try {
      const data: pasteboard.PasteData = await pasteboard.getSystemPasteboard().getData();
      if (data.getRecordCount() <= 0) {
        const empty: ClipboardImageImport = {
          ok: false, path: '', size: 0, width: 0, height: 0, rejectReason: 'clipboard_empty'
        };
        return empty;
      }
      const record: pasteboard.PasteDataRecord = data.getRecord(0);
      if (record.mimeType !== pasteboard.MIMETYPE_PIXELMAP) {
        const mismatch: ClipboardImageImport = {
          ok: false, path: '', size: 0, width: 0, height: 0, rejectReason: 'mime_mismatch'
        };
        return mismatch;
      }
      const pixelMap: image.PixelMap = record.pixelMap;
      try {
        const info: image.ImageInfo = await pixelMap.getImageInfo();
        const width: number = info.size.width;
        const height: number = info.size.height;
        const pixelBytes: number = width * height * BYTES_PER_PIXEL;
        if (pixelBytes > CLIPBOARD_MAX_BYTES) {
          this.log(`粘贴导入图片拒收：像素 ${pixelBytes} 字节超 64MB 上限`);
          const oversize: ClipboardImageImport = {
            ok: false, path: '', size: 0, width: width, height: height, rejectReason: 'pixel_oversize'
          };
          return oversize;
        }
        const packer: image.ImagePacker = image.createImagePacker();
        let packed: ArrayBuffer;
        try {
          const options: image.PackingOption = { format: PNG_FORMAT, quality: PACK_QUALITY };
          packed = await packer.packing(pixelMap, options);
        } finally {
          await packer.release();
        }
        if (!fs.accessSync(dir)) {
          fs.mkdirSync(dir, true);
        }
        const path: string = `${dir}/${CLIPBOARD_IMAGE_NAME}`;
        const file: fs.File = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(file.fd, packed);
        fs.closeSync(file);
        const size: number = fs.statSync(path).size;
        this.log(`粘贴导入图片 ${width}x${height} PNG 落盘 ${size} 字节`);
        const imported: ClipboardImageImport = {
          ok: true, path: path, size: size, width: width, height: height, rejectReason: ''
        };
        return imported;
      } finally {
        await pixelMap.release();
      }
    } catch (err) {
      const failed: ClipboardImageImport = {
        ok: false, path: '', size: 0, width: 0, height: 0, rejectReason: (err as Error).message
      };
      return failed;
    }
  }

  /**
   * 写文本：UTF-8 字节数 64MB 预检→createData(TEXT_PLAIN)→setData。
   * 抑制簿记不在本件（门在 runtime Coordinator 包调用，单一职责）。
   */
  async writeText(text: string): Promise<void> {
    const byteLength: number = encodeUtf8(text).byteLength;
    if (byteLength > CLIPBOARD_MAX_BYTES) {
      this.log(`写文本拒收：${byteLength} 字节超 64MB 上限`);
      throw new Error('clipboard_text_oversize');
    }
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    await pasteboard.getSystemPasteboard().setData(data);
    this.log(`写文本完成 ${byteLength} 字节`);
  }

  /**
   * 写图片（收向写回形态）：fs 读 PNG→createImageSource→createPixelMap→
   * 像素字节 64MB 预检→createData(PIXELMAP)→setData；像素内存用毕即释放。
   */
  async writeImageFile(path: string): Promise<void> {
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    let buffer: ArrayBuffer;
    try {
      const stat: fs.Stat = fs.statSync(path);
      buffer = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buffer);
    } finally {
      fs.closeSync(file);
    }
    const source: image.ImageSource = image.createImageSource(buffer);
    let pixelMap: image.PixelMap;
    try {
      pixelMap = await source.createPixelMap();
    } finally {
      await source.release();
    }
    try {
      const info: image.ImageInfo = await pixelMap.getImageInfo();
      const pixelBytes: number = info.size.width * info.size.height * BYTES_PER_PIXEL;
      if (pixelBytes > CLIPBOARD_MAX_BYTES) {
        this.log(`写图片拒收：像素 ${pixelBytes} 字节超 64MB 上限`);
        throw new Error('clipboard_image_oversize');
      }
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_PIXELMAP, pixelMap);
      await pasteboard.getSystemPasteboard().setData(data);
      this.log(`写图片完成 ${info.size.width}x${info.size.height}`);
    } finally {
      await pixelMap.release();
    }
  }

  /**
   * 挂载系统 update 回调（重复挂载拒绝幂等）。回调职责由装配侧路由钉面：
   * 仅抑制记账（吞自身写回迟到回调），外部更新零读取零动作（D1 甲）。
   */
  onUpdate(callback: () => void): void {
    if (this.updateListener !== null) {
      this.log('update 监听已在册，重复挂载被拒');
      return;
    }
    this.updateListener = callback;
    pasteboard.getSystemPasteboard().on('update', callback);
    this.log('update 监听已挂');
  }

  /** 卸载 update 回调（与 onUpdate 对称）。 */
  offUpdate(): void {
    const listener: (() => void) | null = this.updateListener;
    if (listener === null) {
      return;
    }
    pasteboard.getSystemPasteboard().off('update', listener);
    this.updateListener = null;
    this.log('update 监听已清理');
  }

  isWatching(): boolean {
    return this.updateListener !== null;
  }
}