/**
 * 截图候选判定与自动发送目标解析纯函数（B 稿 §8.4+D2 甲，host 单测直测）：
 * DISPLAY_NAME screenshot 前缀（大小写不敏感）+date_added 新鲜度窗闭区间
 * [0,60000]（媒体库根订阅会收到历史资产变更，时间判定过滤存量）；glob 排除
 * 规则（零规则全发/单条 '*' 事实关停）；自动发送目标门=watch 开+目标指纹非空+
 * 在表且 trusted 且 online（单设备+必须受信任，broadcast 由必须具体指纹天然
 * 排除）。设备订阅壳（netstack/ScreenshotWatcher）消费本面。
 */
import { globMatch } from './ClipboardRules';
import { SettingsSnapshot, PeerView } from './Snapshot';

/** 截图新鲜度窗：date_added 距 now 超过此值的资产不视作刚截的图。 */
export const SCREENSHOT_FRESH_WINDOW_MS = 60000;

const SCREENSHOT_NAME_PREFIX = 'screenshot';

/**
 * 截图候选判定：screenshot 前缀大小写不敏感+0<=nowMs-dateAddedMs<=60000
 * 闭区间；dateAddedMs 缺失以 0 计（非有限值同口径）=不新鲜。
 */
export function isScreenshotCandidate(displayName: string, dateAddedMs: number, nowMs: number): boolean {
  if (!displayName.toLowerCase().startsWith(SCREENSHOT_NAME_PREFIX)) {
    return false;
  }
  const addedMs: number = Number.isFinite(dateAddedMs) ? dateAddedMs : 0;
  const ageMs: number = nowMs - addedMs;
  return ageMs >= 0 && ageMs <= SCREENSHOT_FRESH_WINDOW_MS;
}

/** 排除规则命中判定：globMatch 任一命中即 true；零规则=false（全发）。 */
export function matchesExcludeRules(rules: string[], displayName: string): boolean {
  for (const rule of rules) {
    if (globMatch(rule, displayName)) {
      return true;
    }
  }
  return false;
}

/** 规则表增：空串/既有重复拒绝——返回原序新数组（原数组不动）。 */
export function addExcludeRule(rules: string[], pattern: string): string[] {
  if (pattern === '' || rules.indexOf(pattern) >= 0) {
    return rules.slice();
  }
  return rules.concat([pattern]);
}

/** 规则表删：不存在=no-op 新数组（原数组不动）。 */
export function removeExcludeRule(rules: string[], pattern: string): string[] {
  return rules.filter((rule: string): boolean => rule !== pattern);
}

/**
 * 自动发送目标解析：screenshotWatch 开+screenshotTarget 非空+该指纹在 peers
 * 且 trusted 且 online→返回在表对位 PeerView；任一不满足→null（不发送零出站
 * 会话）。缺省字段消费兜底：watch→false（默认关）/target→''（未选择）。
 */
export function screenshotSendTarget(settings: SettingsSnapshot, peers: PeerView[]): PeerView | null {
  if (!(settings.screenshotWatch ?? false)) {
    return null;
  }
  const target: string = settings.screenshotTarget ?? '';
  if (target === '') {
    return null;
  }
  for (const view of peers) {
    if (view.fingerprint === target && view.trusted && view.online) {
      return view;
    }
  }
  return null;
}
