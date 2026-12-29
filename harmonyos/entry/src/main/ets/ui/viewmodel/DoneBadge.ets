/**
 * S07 落地徽章落盘域判定纯函数（host 可验）：按实际终路径前缀判落盘域——
 * 媒体库 URI（file://media/，D3 关态后置清理后 sourcePath=galleryUri）→gallery；
 * 公共下载目录（停机坪）真实路径前缀命中→public；其余（沙箱兜底等）→sandbox；
 * 空路径（剪贴板形态等零落盘）→none。诚实呈现口径：不误显公共域。
 * gallery 域判定置公共根前缀之前（media URI 永不匹配下载/沙箱真实路径前缀，
 * 存量三态行为不变）。图库域正交徽章 galleryBadge 另维呈现。
 */

export type SavedBadgeDomain = 'public' | 'sandbox' | 'gallery' | 'none';

/** 媒体库 URI 前缀单源（与 RevealGateway MEDIA_URI_PREFIX 同源）。 */
export const MEDIA_URI_PREFIX = 'file://media/';

/**
 * 落盘域判定：publicRoot=引擎现势停机坪公共真实路径（''=沙箱兜底态）；media URI
 * 前缀命中→gallery（优先）；终路径以公共根为前缀→public；其余→sandbox。
 */
export function badgeDomain(finalPath: string, publicRoot: string): SavedBadgeDomain {
  if (finalPath === '') {
    return 'none';
  }
  if (finalPath.startsWith(MEDIA_URI_PREFIX)) {
    return 'gallery';
  }
  if (publicRoot !== '' && finalPath.startsWith(publicRoot)) {
    return 'public';
  }
  return 'sandbox';
}

/** 图库域正交徽章三态（saved 已存／manual 兜底按钮态／none 不出）。 */
export type GalleryBadgeState = 'saved' | 'manual' | 'none';

/**
 * 图库域徽章判定（与落盘域正交）：galleryUri 非空→saved；eligible（媒体 ∧ 图库开关开）
 * ∧ 未存→manual（SaveButton 兜底态）；其余→none。
 */
export function galleryBadge(galleryUri: string, eligible: boolean): GalleryBadgeState {
  if (galleryUri !== '') {
    return 'saved';
  }
  return eligible ? 'manual' : 'none';
}