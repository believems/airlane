/**
 * QR 裸矩阵纯函数（B 稿 §8.2/§9 类库优先定档）：@ohos/qr-code-generator
 * （MIT，纯 ArkTS 零外部依赖）encodeText 出 QR 矩阵，逐格 getModule(x,y) 抄成
 * boolean[][]。Ecc.MEDIUM 版本自适应（承袭 PoC 定值）；零设备 API——渲染面
 * 移交组件域（Canvas 矩阵绘制），host 单测直测矩阵形态。
 */
import { qrcodegen } from '@ohos/qr-code-generator';

/** QR 裸矩阵（size=模块边长，modules[y][x] 暗块 true）。 */
export interface QrMatrix {
  size: number;
  modules: boolean[][];
}

/** 文本 → QR 裸矩阵（Ecc.MEDIUM，版本自适应；同文本确定性输出）。 */
export function qrMatrixOf(text: string): QrMatrix {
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
  const matrix: QrMatrix = { size: size, modules: modules };
  return matrix;
}
