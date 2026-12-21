import { qrcodegen } from '@ohos/qr-code-generator';
import { image } from '@kit.ImageKit';
import { PocLog } from '../PocLog';

/**
 * QR 生成选型落地（类库优先铁律）：@ohos/qr-code-generator V2.0.3（MIT，
 * openharmony-sig 维护，纯 ArkTS 无外部依赖）。encodeText 出 QR 矩阵
 * （QrCode.size/getModule），本模块把矩阵按 scale 放大 + border 静区填
 * RGBA_8888 经 image.createPixelMap 渲染为 PixelMap 供自检台 Image 展示。
 * 矩阵生成为纯函数（单测直测）；PixelMap 渲染依赖 ImageKit，真机呈现后置。
 * 对照：SDK @kit.ScanKit generateBarcode.createBarcode 亦能直出 PixelMap，
 * 但属 HMS syscap（SystemCapability.Multimedia.Scan.GenerateBarcode），
 * 且不出裸矩阵；PoC 取 MIT 三方库保矩阵可测与零 syscap 依赖。
 */
export const POC_QR_SCALE = 8;
export const POC_QR_BORDER = 2;
const POC_QR_RGBA_BYTES = 4;

export interface PocQrMatrix {
  size: number;
  modules: boolean[][];
}

export interface PocQrRenderResult {
  pixelMap: image.PixelMap;
  side: number;
  moduleCount: number;
}

/**
 * 纯函数：文本 → QR 矩阵（Ecc.MEDIUM，版本自适应）。
 * 逐格 getModule(x,y) 抄成 boolean[][]，供渲染与单测共用。
 */
export function pocQrGenerate(text: string): PocQrMatrix {
  const qr: qrcodegen.QrCode = qrcodegen.QrCode.encodeText(text, qrcodegen.QrCode.Ecc.MEDIUM);
  const size: number = qr.size;
  const modules: boolean[][] = [];
  for (let y = 0; y < size; y++) {
    const row: boolean[] = [];
    for (let x = 0; x < size; x++) {
      row.push(qr.getModule(x, y));
    }
    modules.push(row);
  }
  const matrix: PocQrMatrix = { size: size, modules: modules };
  PocLog.append('qr', `矩阵生成 size=${size} version=${qr.version} text=${text}`);
  return matrix;
}

/**
 * 矩阵 → PixelMap：side=(size+2*border)*scale，白底黑块 RGBA_8888。
 * 先整幅填白（含静区），再对每个暗模块填 scale×scale 黑块。
 */
export async function pocQrRenderPixelMap(matrix: PocQrMatrix): Promise<PocQrRenderResult> {
  const scale: number = POC_QR_SCALE;
  const border: number = POC_QR_BORDER;
  const side: number = (matrix.size + border * 2) * scale;
  const buffer: ArrayBuffer = new ArrayBuffer(side * side * POC_QR_RGBA_BYTES);
  const view: Uint8Array = new Uint8Array(buffer);
  for (let i = 0; i < view.length; i += POC_QR_RGBA_BYTES) {
    view[i] = 0xff;
    view[i + 1] = 0xff;
    view[i + 2] = 0xff;
    view[i + 3] = 0xff;
  }
  for (let my = 0; my < matrix.size; my++) {
    for (let mx = 0; mx < matrix.size; mx++) {
      if (!matrix.modules[my][mx]) {
        continue;
      }
      const px0: number = (mx + border) * scale;
      const py0: number = (my + border) * scale;
      for (let dy = 0; dy < scale; dy++) {
        for (let dx = 0; dx < scale; dx++) {
          const idx: number = ((py0 + dy) * side + (px0 + dx)) * POC_QR_RGBA_BYTES;
          view[idx] = 0x00;
          view[idx + 1] = 0x00;
          view[idx + 2] = 0x00;
          view[idx + 3] = 0xff;
        }
      }
    }
  }
  const options: image.InitializationOptions = {
    size: { width: side, height: side },
    pixelFormat: image.PixelMapFormat.RGBA_8888,
    editable: true
  };
  const pixelMap: image.PixelMap = await image.createPixelMap(buffer, options);
  const result: PocQrRenderResult = { pixelMap: pixelMap, side: side, moduleCount: matrix.size };
  PocLog.append('qr', `PixelMap 渲染 ${side}x${side}（模块 ${matrix.size} scale=${scale} border=${border}）`);
  return result;
}
