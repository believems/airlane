import { describe, it, expect } from '@ohos/hypium';
import { qrMatrixOf, QrMatrix } from '../main/ets/ui/viewmodel/QrMatrix';

/**
 * QR 裸矩阵纯函数单测（@ohos/qr-code-generator MIT 库封装，PocQr 断言迁移保锚）：
 * URL 形态矩阵非空/尺寸合理（version*4+17，21..177）/行宽一致/三定位图形角点
 * 暗块+中心暗块+邻格白+定时图形交替/短文最小版本/长文版本增长；确定性
 * （同文本两次生成全等）/布尔值域/口令开带 token 长链版本自适应。
 * PixelMap 渲染面移交组件域（Canvas），不在本地单测面。
 */
export default function qrMatrixTest() {
  describe('QrMatrixTest', () => {
    it('urlMatrix_nonEmptyAndSquare', 0, () => {
      const matrix: QrMatrix = qrMatrixOf('http://192.168.1.100:53319');
      expect(matrix.size > 0).assertTrue();
      expect(matrix.modules.length).assertEqual(matrix.size);
      for (const row of matrix.modules) {
        expect(row.length).assertEqual(matrix.size);
      }
    });

    it('urlMatrix_sizeInVersionRange', 0, () => {
      const matrix: QrMatrix = qrMatrixOf('http://192.168.1.100:53319');
      // QR Model 2：size=version*4+17，version 1..40 → 21..177
      expect(matrix.size >= 21).assertTrue();
      expect(matrix.size <= 177).assertTrue();
      expect((matrix.size - 17) % 4).assertEqual(0);
    });

    it('finderPatterns_cornerModulesDark', 0, () => {
      const matrix: QrMatrix = qrMatrixOf('http://192.168.1.100:53319');
      const s: number = matrix.size;
      // 三定位图形外框角点必为暗块
      expect(matrix.modules[0][0]).assertTrue();
      expect(matrix.modules[0][s - 1]).assertTrue();
      expect(matrix.modules[s - 1][0]).assertTrue();
      // 定位图形中心 3x3 暗块
      expect(matrix.modules[3][3]).assertTrue();
      // 定位图形内白环
      expect(matrix.modules[1][1]).assertFalse();
    });

    it('timingPattern_alternates', 0, () => {
      const matrix: QrMatrix = qrMatrixOf('http://192.168.1.100:53319');
      // 水平定时图形 row6 自 col8 起暗白交替
      expect(matrix.modules[6][8]).assertTrue();
      expect(matrix.modules[6][9]).assertFalse();
      expect(matrix.modules[6][10]).assertTrue();
    });

    it('shortText_minVersionSize21', 0, () => {
      const matrix: QrMatrix = qrMatrixOf('A');
      expect(matrix.size).assertEqual(21);
    });

    it('longerText_growsVersion', 0, () => {
      const short: QrMatrix = qrMatrixOf('A');
      const long: QrMatrix = qrMatrixOf('http://192.168.100.200:53319/some/longer/path?query=1');
      expect(long.size >= short.size).assertTrue();
    });

    it('matrix_deterministicForUrl', 0, () => {
      const first: QrMatrix = qrMatrixOf('http://192.168.1.20:53319');
      const second: QrMatrix = qrMatrixOf('http://192.168.1.20:53319');
      expect(first.size).assertEqual(second.size);
      expect(first.modules.length).assertEqual(second.modules.length);
      for (let y = 0; y < first.size; y++) {
        for (let x = 0; x < first.size; x++) {
          expect(first.modules[y][x]).assertEqual(second.modules[y][x]);
        }
      }
    });

    it('matrix_squareAndNonEmpty', 0, () => {
      const matrix: QrMatrix = qrMatrixOf('http://192.168.1.20:53319');
      expect(matrix.size > 0).assertTrue();
      expect(matrix.modules.length).assertEqual(matrix.size);
      for (const row of matrix.modules) {
        expect(row.length).assertEqual(matrix.size);
        for (const cell of row) {
          expect(typeof cell === 'boolean').assertTrue();
        }
      }
    });

    it('matrix_growsWithText', 0, () => {
      // 短链 vs 口令开带 token 长链→长文版本自适应（size 不减）
      const short: QrMatrix = qrMatrixOf('http://192.168.1.20:53319');
      const long: QrMatrix = qrMatrixOf('http://192.168.1.20:53319/t/abcd2345');
      expect(long.size >= short.size).assertTrue();
    });
  });
}
