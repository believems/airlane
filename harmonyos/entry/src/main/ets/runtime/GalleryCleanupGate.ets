/**
 * 后置清理 per-batch 计数闸纯函数（host 可验）：图库保存成功 ∧ 快照下载副本
 * 开关关→登记清理意向；待双 sink（clipboard＋gallery）各自报落定（成功/失败/跳过
 * 均可）才放行 unlink＋sourcePath 改写。域隔离保持（不串接两 sink）；两道顺序红线
 * （先存后删＋清理不得先于/打断剪贴板图片写回）由「双落定才放行」承载。超时兜底
 * （GALLERY_CLEANUP_TIMEOUT_MS）按落定计为防御上限，由引擎计时器驱动。
 */

/** 清理意向（图库成功后登记：待删下载/沙箱副本终路径＋回补的图库资产 URI）。 */
export interface CleanupIntent {
  finalPath: string;
  galleryUri: string;
}

/** 批清理闸状态（双 sink 落定标志＋清理意向集）。 */
export interface BatchCleanupState {
  clipboardSettled: boolean;
  gallerySettled: boolean;
  intents: CleanupIntent[];
}

/** 计数闸超时兜底（ms）：超时按落定计如实打点，防御上限（正常路径秒级落定）。 */
export const GALLERY_CLEANUP_TIMEOUT_MS = 30000;

/** 初始闸状态（双未落定＋零意向）。 */
export function initialCleanupState(): BatchCleanupState {
  const state: BatchCleanupState = { clipboardSettled: false, gallerySettled: false, intents: [] };
  return state;
}

/** 落定报告（domain 域隔离；返回新态，不改入参）。 */
export function withSinkSettled(state: BatchCleanupState, domain: 'clipboard' | 'gallery'): BatchCleanupState {
  const next: BatchCleanupState = {
    clipboardSettled: state.clipboardSettled || domain === 'clipboard',
    gallerySettled: state.gallerySettled || domain === 'gallery',
    intents: state.intents
  };
  return next;
}

/** 清理意向登记（返回新态，意向追加）。 */
export function withCleanupIntent(state: BatchCleanupState, intent: CleanupIntent): BatchCleanupState {
  const intents: CleanupIntent[] = state.intents.slice();
  intents.push(intent);
  const next: BatchCleanupState = {
    clipboardSettled: state.clipboardSettled,
    gallerySettled: state.gallerySettled,
    intents: intents
  };
  return next;
}

/** 放行判定：有意向 ∧ 双落定（无清理意向零闸开销——引擎侧双落定即清簿）。 */
export function cleanupReady(state: BatchCleanupState): boolean {
  return state.intents.length > 0 && state.clipboardSettled && state.gallerySettled;
}