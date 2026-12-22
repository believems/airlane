import { describe, it, expect } from '@ohos/hypium';
import { ConfigurationConstant } from '@kit.AbilityKit';
import { AppViewModel, resolveEffectiveColorMode, appearanceColorModeOf,
  shouldApplyAppearance } from '../main/ets/ui/AppModels';
import { SettingsSnapshot, mergeSnapshot } from '../main/ets/runtime/Snapshot';
import { AccessGate } from '../main/ets/core/security/AccessPolicy';

/** 投影测试设置载体（六字段字面量——Constraint 16 存量形态，appearance 缺省）。 */
function projectionSettings(): SettingsSnapshot {
  const settings: SettingsSnapshot = {
    gate: AccessGate.ASK,
    notifyRequest: true,
    notifyComplete: true,
    notifyFail: true,
    alias: '我的鸿蒙设备',
    language: 'zh_CN'
  };
  return settings;
}

/**
 * 外观三档逻辑单测：解析六格矩阵/系统枚举映射/幂等 gate/模型投影。
 */
export default function appearanceTest() {
  describe('AppearanceTest', () => {
    it('resolve_sixCellMatrix', 0, () => {
      // 手动档压系统（light/dark 直通）；system 档随系统深浅两态
      expect(resolveEffectiveColorMode('light', false)).assertEqual('light');
      expect(resolveEffectiveColorMode('light', true)).assertEqual('light');
      expect(resolveEffectiveColorMode('dark', false)).assertEqual('dark');
      expect(resolveEffectiveColorMode('dark', true)).assertEqual('dark');
      expect(resolveEffectiveColorMode('system', false)).assertEqual('light');
      expect(resolveEffectiveColorMode('system', true)).assertEqual('dark');
    });

    it('colorModeMap_threeTiers', 0, () => {
      expect(appearanceColorModeOf('dark')).assertEqual(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      expect(appearanceColorModeOf('light')).assertEqual(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      expect(appearanceColorModeOf('system')).assertEqual(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    });

    it('gate_differentTiersTrue', 0, () => {
      expect(shouldApplyAppearance('light', 'dark')).assertTrue();
      expect(shouldApplyAppearance('dark', 'system')).assertTrue();
      expect(shouldApplyAppearance('system', 'light')).assertTrue();
    });

    it('gate_nullThenStable', 0, () => {
      // null 首调恒 true（初始档必应用）；同值 false（幂等零重调）
      expect(shouldApplyAppearance(null, 'system')).assertTrue();
      expect(shouldApplyAppearance('system', 'system')).assertFalse();
      expect(shouldApplyAppearance(null, 'dark')).assertTrue();
    });

    it('effective_nullSnapshotFollowsSystem', 0, () => {
      // 无快照兜底 system 档：随 systemDark 两态（缺省 false 浅色保锚）
      const model: AppViewModel = new AppViewModel();
      expect(model.effectiveColorMode()).assertEqual('light');
      model.systemDark = true;
      expect(model.effectiveColorMode()).assertEqual('dark');
    });

    it('effective_manualTierOverridesSystem', 0, () => {
      // 手动档压系统：dark 档浅色系统仍深/light 档深色系统仍浅
      const model: AppViewModel = new AppViewModel();
      const dark: SettingsSnapshot = projectionSettings();
      dark.appearance = 'dark';
      model.applySnapshot(mergeSnapshot(1, [], [], null, [], dark, ''));
      expect(model.effectiveColorMode()).assertEqual('dark');
      const light: SettingsSnapshot = projectionSettings();
      light.appearance = 'light';
      model.systemDark = true;
      model.applySnapshot(mergeSnapshot(2, [], [], null, [], light, ''));
      expect(model.effectiveColorMode()).assertEqual('light');
    });

    it('effective_missingAppearanceFallsBack', 0, () => {
      // 快照 settings 无 appearance 键（六字段字面量）→ system 档随系统深浅
      const model: AppViewModel = new AppViewModel();
      model.applySnapshot(mergeSnapshot(1, [], [], null, [], projectionSettings(), ''));
      model.systemDark = true;
      expect(model.effectiveColorMode()).assertEqual('dark');
      model.systemDark = false;
      expect(model.effectiveColorMode()).assertEqual('light');
    });
  });
}
