import { describe, it, expect } from '@ohos/hypium';
import { tokenColor } from '../main/ets/ui/theme/Token';

/**
 * 色彩 token 双值钉值单测：brand 基线值/双值对钉值/22 名双档非空。
 */
export default function tokenTest() {
  describe('TokenTest', () => {
    it('tokenBrand_lightBaseline', 0, () => {
      expect(tokenColor('brand', 'light')).assertEqual('#0A59F7');
    });

    it('tokenNewPairs_valuesPinned', 0, () => {
      // 浮层底双值对（深色浮层亮于页面底的亮度阶，观感对齐系统深色 toast）
      expect(tokenColor('overlayBackground', 'light')).assertEqual('#CC191A1C');
      expect(tokenColor('overlayBackground', 'dark')).assertEqual('#CC2E3033');
      // 浮层白透次级钮底/组件投影：双档同值（对比语义非主题语义）
      expect(tokenColor('overlayButton', 'light')).assertEqual('#33FFFFFF');
      expect(tokenColor('overlayButton', 'dark')).assertEqual('#33FFFFFF');
      expect(tokenColor('shadowColor', 'light')).assertEqual('#1A000000');
      expect(tokenColor('shadowColor', 'dark')).assertEqual('#1A000000');
      // 胶囊玻璃底色（浅色白透/深色深灰透，真机观感校准初值钉住防漂移）
      expect(tokenColor('floatBarBackground', 'light')).assertEqual('#99FFFFFF');
      expect(tokenColor('floatBarBackground', 'dark')).assertEqual('#99202224');
    });

    it('tokenKnownNames_lightDarkNonEmpty', 0, () => {
      const names: string[] = ['brand', 'brandGradient', 'pageBackground', 'cardBackground',
        'groupBackground', 'textPrimary', 'textSecondary', 'textTertiary',
        'success', 'successSoft', 'danger', 'dangerSoft', 'warning', 'warningSoft',
        'purple', 'purpleSoft', 'pressed', 'selected',
        'overlayBackground', 'overlayButton', 'shadowColor', 'floatBarBackground'];
      expect(names.length).assertEqual(22);
      for (const name of names) {
        expect(tokenColor(name, 'light') !== '').assertTrue();
        expect(tokenColor(name, 'dark') !== '').assertTrue();
      }
    });
  });
}
