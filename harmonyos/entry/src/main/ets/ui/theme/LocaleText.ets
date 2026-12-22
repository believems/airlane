/**
 * 应用内语言偏好的字符串解析：resourceManager 常规配置跟随系统语言，
 * 应用偏好语言（i18n.System.setAppPreferredLanguage）只作用于 $r 渲染管线；
 * 命令式取串（Toast/拼接文案）经本模块按应用偏好语言覆写 locale 解析，
 * 与 $r 渲染同口径。
 */
import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { resourceManager } from '@kit.LocalizationKit';

/** 按应用偏好语言覆写 locale 的资源管理器（偏好未设时回落系统配置）。 */
function localeManager(context: common.UIAbilityContext): resourceManager.ResourceManager {
  const preferred: string = i18n.System.getAppPreferredLanguage();
  if (preferred === '') {
    return context.resourceManager;
  }
  const config: resourceManager.Configuration = context.resourceManager.getOverrideConfiguration();
  config.locale = preferred;
  return context.resourceManager.getOverrideResourceManager(config);
}

/** 命令式取串（随应用偏好语言）。 */
export function localeString(context: common.UIAbilityContext, res: Resource): string {
  return localeManager(context).getStringSync(res);
}

/** 命令式取串带占位参数（随应用偏好语言）。 */
export function localeStringFormat(context: common.UIAbilityContext, res: Resource,
  ...args: (string | number)[]): string {
  return localeManager(context).getStringSync(res, ...args);
}
