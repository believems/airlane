/**
 * preferences 设置快照库（非秘密设置：门卫档/三通知开关/本机别名/语言＋
 * 剪贴板/截图/Web 分享/下载目录/外观五域）：
 * 键值全量快照写，损坏恢复语义——null/坏 JSON/非对象载荷回退默认档，合法
 * 部分覆盖其余默认，未知键一律忽略（装载不因持久化侧的多余内容报错）。
 * SettingsSnapshot 定义单源在 runtime/Snapshot（快照模型
 * settings 面），本模块 re-export 供持久化消费侧单点引入。prefs=null 内存态
 * （host/emulator 兜底，load 返回当前内存值，初始默认档）。
 */
import { preferences } from '@kit.ArkData';
import { AccessGate } from '../core/security/AccessPolicy';
import { AppearanceSetting, SettingsSnapshot } from '../runtime/Snapshot';

export { SettingsSnapshot };

const SETTINGS_KEY = 'airlane_settings';

/** preferences 存储名（装配侧共用单源）。 */
export const SETTINGS_STORE_NAME = 'airlane-settings';

/**
 * 默认档：gate=ASK（每次询问）、三通知开、alias 回退名「我的鸿蒙设备」、
 * language 跟随系统 zh_CN 兜底（设备侧系统语言读取由装配侧 i18n 面承载）；
 * 剪贴板双开关开（写回自动化另受配对目标门槛）、截图监视与 Web 分享关、
 * 目标/口令/目录 URI 空（未选择/口令关/沙箱兜底）、排除规则空（全发）、
 * appearance=system（跟随系统深浅）。
 */
export function defaultSettings(): SettingsSnapshot {
  const settings: SettingsSnapshot = {
    gate: AccessGate.ASK,
    notifyRequest: true,
    notifyComplete: true,
    notifyFail: true,
    alias: '我的鸿蒙设备',
    language: 'zh_CN',
    clipboardTextSync: true,
    clipboardImageSync: true,
    clipboardTarget: '',
    screenshotWatch: false,
    screenshotTarget: '',
    screenshotRules: [],
    webShare: false,
    webShareToken: '',
    publicDownloadUri: '',
    appearance: 'system',
    galleryAutoSave: true,
    galleryKeepDownloadCopy: true,
    galleryPermissionRequested: false
  };
  return settings;
}

function gateOf(record: Record<string, Object>, fallback: AccessGate): AccessGate {
  const raw: Object | undefined = record['gate'];
  if (typeof raw !== 'string') {
    return fallback;
  }
  const value: string = raw as string;
  if (value === AccessGate.OFF) {
    return AccessGate.OFF;
  }
  if (value === AccessGate.TRUSTED_ONLY) {
    return AccessGate.TRUSTED_ONLY;
  }
  if (value === AccessGate.ASK) {
    return AccessGate.ASK;
  }
  if (value === AccessGate.FULL_ACCESS) {
    return AccessGate.FULL_ACCESS;
  }
  return fallback;
}

function booleanOf(record: Record<string, Object>, key: string, fallback: boolean): boolean {
  const raw: Object | undefined = record[key];
  return typeof raw === 'boolean' ? raw as boolean : fallback;
}

/** 指纹/URI/令牌字符串项：非字符串回落 ''（'' 为合法未选态原样保留）。 */
function stringOf(record: Record<string, Object>, key: string): string {
  const raw: Object | undefined = record[key];
  return typeof raw === 'string' ? raw as string : '';
}

/** 规则数组项：非数组回落 []；数组逐项过滤，仅保留字符串项。 */
function stringArrayOf(record: Record<string, Object>, key: string): string[] {
  const raw: Object | undefined = record[key];
  if (!Array.isArray(raw)) {
    return [];
  }
  const items: Object[] = raw as Object[];
  const rules: string[] = [];
  for (const item of items) {
    if (typeof item === 'string') {
      rules.push(item as string);
    }
  }
  return rules;
}

/** 损坏恢复解析：null/坏 JSON/非对象→默认档；合法字段逐项覆盖（非法值回落默认）。 */
export function parseSettings(json: string | null): SettingsSnapshot {
  const defaults: SettingsSnapshot = defaultSettings();
  if (json === null) {
    return defaults;
  }
  let parsed: Object;
  try {
    parsed = JSON.parse(json) as Object;
  } catch (err) {
    return defaults;
  }
  if (parsed === null || typeof parsed !== 'object') {
    return defaults;
  }
  const record: Record<string, Object> = parsed as Record<string, Object>;
  const aliasRaw: Object | undefined = record['alias'];
  const languageRaw: Object | undefined = record['language'];
  const languageValue: string = typeof languageRaw === 'string' ? languageRaw as string : '';
  const appearanceRaw: Object | undefined = record['appearance'];
  const appearanceValue: string = typeof appearanceRaw === 'string' ? appearanceRaw as string : '';
  const appearance: AppearanceSetting = appearanceValue === 'light' ? 'light' :
    (appearanceValue === 'dark' ? 'dark' : 'system');
  const settings: SettingsSnapshot = {
    gate: gateOf(record, defaults.gate),
    notifyRequest: booleanOf(record, 'notifyRequest', defaults.notifyRequest),
    notifyComplete: booleanOf(record, 'notifyComplete', defaults.notifyComplete),
    notifyFail: booleanOf(record, 'notifyFail', defaults.notifyFail),
    alias: typeof aliasRaw === 'string' && (aliasRaw as string) !== '' ? aliasRaw as string : defaults.alias,
    language: languageValue === 'en_US' ? 'en_US' : 'zh_CN',
    clipboardTextSync: booleanOf(record, 'clipboardTextSync', true),
    clipboardImageSync: booleanOf(record, 'clipboardImageSync', true),
    clipboardTarget: stringOf(record, 'clipboardTarget'),
    screenshotWatch: booleanOf(record, 'screenshotWatch', false),
    screenshotTarget: stringOf(record, 'screenshotTarget'),
    screenshotRules: stringArrayOf(record, 'screenshotRules'),
    webShare: booleanOf(record, 'webShare', false),
    webShareToken: stringOf(record, 'webShareToken'),
    publicDownloadUri: stringOf(record, 'publicDownloadUri'),
    appearance: appearance,
    galleryAutoSave: booleanOf(record, 'galleryAutoSave', true),
    galleryKeepDownloadCopy: booleanOf(record, 'galleryKeepDownloadCopy', true),
    galleryPermissionRequested: booleanOf(record, 'galleryPermissionRequested', false)
  };
  return settings;
}

export class SettingsStore {
  private prefs: preferences.Preferences | null;
  private memoryValue: SettingsSnapshot = defaultSettings();

  constructor(prefs: preferences.Preferences | null) {
    this.prefs = prefs;
  }

  async load(): Promise<SettingsSnapshot> {
    const prefs: preferences.Preferences | null = this.prefs;
    if (prefs === null) {
      return this.memoryValue;
    }
    const raw: preferences.ValueType = await prefs.get(SETTINGS_KEY, '');
    const json: string | null = typeof raw === 'string' ? raw as string : null;
    return parseSettings(json);
  }

  async save(snapshot: SettingsSnapshot): Promise<void> {
    this.memoryValue = snapshot;
    const prefs: preferences.Preferences | null = this.prefs;
    if (prefs === null) {
      return;
    }
    await prefs.put(SETTINGS_KEY, JSON.stringify(snapshot));
    await prefs.flush();
  }
}