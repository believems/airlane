import { describe, it, expect } from '@ohos/hypium';
import { pocQrGenerate, PocQrMatrix } from '../main/ets/poc/qr/PocQr';

/**
 * QR 矩阵生成纯函数单测（@ohos/qr-code-generator MIT 库封装）：
 * URL 形态矩阵非空/尺寸合理（version*4+17，21..177）/行宽一致/
 * 三定位图形角点暗块 + 中心暗块 + 邻格白 + 定时图形交替。
 * PixelMap 渲染依赖 ImageKit，真机呈现后置，不在本地单测面。
 */
export default function pocQrTest() {
  describe('PocQrTest', () => {
    it('urlMatrix_nonEmptyAndSquare', 0, () => {
      const matrix: PocQrMatrix = pocQrGenerate('http://192.168.1.100:53319');
      expect(matrix.size > 0).assertTrue();
      expect(matrix.modules.length).assertEqual(matrix.size);
      for (const row of matrix.modules) {
        expect(row.length).assertEqual(matrix.size);
      }
    });

    it('urlMatrix_sizeInVersionRange', 0, () => {
      const matrix: PocQrMatrix = pocQrGenerate('http://192.168.1.100:53319');
      // QR Model 2：size=version*4+17，version 1..40 → 21..177
      expect(matrix.size >= 21).assertTrue();
      expect(matrix.size <= 177).assertTrue();
      expect((matrix.size - 17) % 4).assertEqual(0);
    });

    it('finderPatterns_cornerModulesDark', 0, () => {
      const matrix: PocQrMatrix = pocQrGenerate('http://192.168.1.100:53319');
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
      const matrix: PocQrMatrix = pocQrGenerate('http://192.168.1.100:53319');
      // 水平定时图形 row6 自 col8 起暗白交替
      expect(matrix.modules[6][8]).assertTrue();
      expect(matrix.modules[6][9]).assertFalse();
      expect(matrix.modules[6][10]).assertTrue();
    });

    it('shortText_minVersionSize21', 0, () => {
      const matrix: PocQrMatrix = pocQrGenerate('A');
      expect(matrix.size).assertEqual(21);
    });

    it('longerText_growsVersion', 0, () => {
      const short: PocQrMatrix = pocQrGenerate('A');
      const long: PocQrMatrix = pocQrGenerate('http://192.168.100.200:53319/some/longer/path?query=1');
      expect(long.size >= short.size).assertTrue();
    });
  });
}
