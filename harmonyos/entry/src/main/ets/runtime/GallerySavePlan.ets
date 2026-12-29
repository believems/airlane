/**
 * 图库落地计划与判定纯函数（机库域，host 可验，零设备 API 直依）：接收完成逐
 * saved 三分档计划（save 即存／pending 待存／skip 跳过）＋title 净化＋权限三态
 * 判定＋补存失败分档＋建资语境选型（SaveButton 安全组件短时授权 vs 常驻
 * WRITE_IMAGEVIDEO 权限两语境分立，语境错配在 media 库校验链被拒包装 401）＋
 * createAsset/首开重试环编排（runCreateOpenWithRetry 设备操作注入，双失败位
 * 拆分 host 钉死）。设备接口 GallerySaveFace 定义于此（netstack/GallerySaveGateway
 * 实现，EngineParts.gallery 消费），快照/结果类型为 runtime 契约面。
 */
import { SavedFileSummary } from '../policy/IncomingTransferHandler';
import { FileMetadata } from '../core/transfer/ProtocolMessages';

/** 媒体类型二值（网关映射 PhotoType.IMAGE/VIDEO，runtime 零设备枚举直依）。 */
export type GalleryPhotoType = 'image' | 'video';

/** 接收会话图库两开关快照（beginSession 快照入会话，在途不受中途切换）。 */
export interface GallerySessionSnapshot {
  autoSave: boolean;
  keepDownloadCopy: boolean;
}

/** 图库保存结果（ok=true 携资产 URI；失败 reason 如实，permissionDenied 供补存分档）。 */
export interface GallerySaveOutcome {
  ok: boolean;
  galleryUri: string;
  reason: string;
  permissionDenied: boolean;
}

/**
 * 建资语境两值：save-button＝SaveButton 安全组件点击回调语境（短时授权令牌，
 * 建资须走 createAssetWithShortTermPermission）；persistent-permission＝常驻
 * WRITE_IMAGEVIDEO 权限语境（普通 createAsset）。语境错配＝401 根因。
 */
export type GallerySaveContext = 'persistent-permission' | 'save-button';

/**
 * 建资 API 选型单源（GallerySaveGateway 消费，host 可验）：语境→photoAccessHelper
 * 建资 API 的唯一映射——save-button（短时授权令牌）→createAssetWithShortTermPermission；
 * persistent-permission（常驻权限）→普通 createAsset。选型翻转即回归。
 */
export type GalleryCreateApi = 'createAsset' | 'createAssetWithShortTermPermission';

export function createApiForContext(context: GallerySaveContext): GalleryCreateApi {
  return context === 'save-button' ? 'createAssetWithShortTermPermission' : 'createAsset';
}

/**
 * 短时授权建资配置（d.ts PhotoCreationConfig 契约镜像，runtime 零设备枚举直依）：
 * title 净化（无扩展名/剔非法字符/长钳，sanitizeGalleryTitle 单源）＋
 * fileNameExtension 小写无点（extensionOf 单源）＋photoType 二值。subtype 不传
 * （短时授权路径仅 DEFAULT 可存）。
 */
export interface GalleryCreationConfig {
  title: string;
  fileNameExtension: string;
  photoType: GalleryPhotoType;
}

export function galleryCreationConfigOf(fileName: string, photoType: GalleryPhotoType): GalleryCreationConfig {
  const config: GalleryCreationConfig = {
    title: sanitizeGalleryTitle(fileName),
    fileNameExtension: extensionOf(fileName),
    photoType: photoType
  };
  return config;
}

/** 机库设备接口（EngineParts.gallery 件面消费，可选+可 null 双兜底）。 */
export interface GallerySaveFace {
  /** 运行时授权（requestPermissionsFromUser＋in-flight 闸防并发双弹）；返回是否授予。 */
  ensurePermission(): Promise<boolean>;
  /** checkAccessToken 活查询（覆盖设置页手动授权翻转，非缓存态）。 */
  isGranted(): Promise<boolean>;
  /**
   * 建资→URI→fileIo copy（源路径直读，无沙箱约束）；失败 ok=false＋reason。
   * context 语境标记（缺省 persistent-permission＝常驻权限语境普通 createAsset）：
   * save-button＝SaveButton 安全组件短时授权语境，建资走
   * createAssetWithShortTermPermission（SaveButton 回调路径专用）。
   */
  saveToGallery(sourcePath: string, fileName: string, photoType: GalleryPhotoType,
    context?: GallerySaveContext): Promise<GallerySaveOutcome>;
  /** getSupportedPhotoFormats 缓存（image＋video 合并，小写无点扩展名清单）。 */
  supportedFormats(): Promise<string[]>;
}

/** BusinessError 兼容形（code 可选，结构化直依不引入 kit——保 host 纯净）。 */
interface CodedError extends Error {
  code?: number;
}

/** media 竞态 EPERM（权限/竞态分档，重试触发码单源）。 */
const EPERM_CODE: number = 13900001;

/** createAsset/首开重试环总预算（两失败位共享上限）。 */
export const CREATE_OPEN_ATTEMPTS: number = 3;
/** 重试退避基值（×attempt 线性放大）。 */
export const CREATE_OPEN_BACKOFF_MS: number = 400;

/**
 * 重试环设备操作注入面（host 双失败位注入验证承载）：建资/开句柄/退避睡眠
 * 三操作注入——netstack/GallerySaveGateway 注入真实 photoAccessHelper/fileIo
 * 操作，host 单测注入计数 fake 钉两失败位语义。
 */
export interface CreateOpenOps {
  /** 建资（返回资产 URI）；EPERM 可重试重建。 */
  createAsset: () => Promise<string>;
  /** 打开资产句柄（返回 fd）；assetUri 已建后 EPERM 仅重开不重建。 */
  openFd: (assetUri: string) => number;
  /** 退避睡眠（ms 注入，host 可记录/瞬时）。 */
  sleep: (ms: number) => Promise<void>;
}

/** 重试环产物（资产 URI＋目标 fd）。 */
export interface CreateOpenOutcome {
  assetUri: string;
  fd: number;
}

/**
 * createAsset→首开重试环编排（拆两失败位，host 可验）：**createAsset 本身
 * EPERM →重跑建资**（建资失败无产物，重试无孤儿）；**assetUri 已建非空而
 * openFd EPERM →仅重试 openFd(assetUri)**（资产已在库，重开句柄不再重跑
 * createAsset，根治「首开竞态重试重建」在媒体库残留 0 字节空资产的孤儿形态）；
 * 两失败位共享 CREATE_OPEN_ATTEMPTS 总预算；其余错误码不重试直抛；退避
 * CREATE_OPEN_BACKOFF_MS×attempt。成功返 {assetUri, fd}。
 */
export async function runCreateOpenWithRetry(ops: CreateOpenOps): Promise<CreateOpenOutcome> {
  let assetUri: string = '';
  for (let attempt: number = 1; attempt <= CREATE_OPEN_ATTEMPTS; attempt++) {
    if (assetUri === '') {
      try {
        assetUri = await ops.createAsset();
      } catch (createErr) {
        const createCode: number = (createErr as CodedError).code ?? -1;
        if (attempt >= CREATE_OPEN_ATTEMPTS || createCode !== EPERM_CODE) {
          throw createErr as Error;
        }
        await ops.sleep(CREATE_OPEN_BACKOFF_MS * attempt);
        continue;
      }
    }
    try {
      const fd: number = ops.openFd(assetUri);
      const outcome: CreateOpenOutcome = { assetUri: assetUri, fd: fd };
      return outcome;
    } catch (openErr) {
      const openCode: number = (openErr as CodedError).code ?? -1;
      if (attempt >= CREATE_OPEN_ATTEMPTS || openCode !== EPERM_CODE) {
        throw openErr as Error;
      }
      await ops.sleep(CREATE_OPEN_BACKOFF_MS * attempt);
    }
  }
  // 末位尝试必经 return/throw 退出，正常路径不可达（类型面兜底）
  throw new Error('create_open_retry_exhausted');
}

/** 图库保存计划项（kind 三分档＋对位/净化/快照载荷）。 */
export interface GallerySavePlanItem {
  kind: 'save' | 'pending' | 'skip';
  fileId: string;
  fileName: string;
  finalPath: string;
  photoType: GalleryPhotoType;
  title: string;
  keepCopy: boolean;
}

/** 权限三态（已授／未请求／已拒）。 */
export type GalleryPermissionState = 'granted' | 'not_requested' | 'denied';

/** MIME→媒体类型（image/*→image，video/*→video，其余 null＝非媒体不入图库）。 */
export function photoTypeOfMime(fileType: string): GalleryPhotoType | null {
  if (fileType.startsWith('image/')) {
    return 'image';
  }
  if (fileType.startsWith('video/')) {
    return 'video';
  }
  return null;
}

/** 文件名→小写无点扩展名（无扩展名返 ''）。 */
export function extensionOf(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  return dot >= 0 ? fileName.substring(dot + 1).toLowerCase() : '';
}

/**
 * title 净化（PhotoCreationConfig 约束）：剔扩展名＋非法字符 `\ / : * ? " ' ` < > | { } [ ]`
 * 剔除＋长度钳 200（title+ext 总长 ≤255 留扩展名余量）；净化后空回落 'AirLane'。
 */
export function sanitizeGalleryTitle(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  const stem: string = dot >= 0 ? fileName.substring(0, dot) : fileName;
  const cleaned: string = stem.replace(/[\\/:*?"'`<>|{}\[\]]/g, '').trim();
  const clamped: string = cleaned.length > 200 ? cleaned.substring(0, 200) : cleaned;
  return clamped !== '' ? clamped : 'AirLane';
}

/**
 * 逐 saved 三分档计划：eligible＝快照图库开关开 ∧ MIME image/video ∧ 扩展名支持
 * ∧ finalPath 非空；eligible ∧ saveAllowed→save／eligible ∧ ¬saveAllowed→pending／
 * ¬eligible→skip。硬失败不入 pending（落定，手动兜底）——pending 仅「未授/受限」延后项。
 * supportedExts 空（未取到）不作格式闸（createAsset 自身对不支持格式报错回落）。
 */
export function planGallerySaves(saved: SavedFileSummary[], files: FileMetadata[],
  snapshot: GallerySessionSnapshot, saveAllowed: boolean, supportedExts: string[]): GallerySavePlanItem[] {
  const items: GallerySavePlanItem[] = [];
  for (const file of saved) {
    let fileType: string = '';
    for (const meta of files) {
      if (meta.id === file.fileId) {
        fileType = meta.fileType;
        break;
      }
    }
    const photoType: GalleryPhotoType | null = photoTypeOfMime(fileType);
    const ext: string = extensionOf(file.fileName);
    const extSupported: boolean = supportedExts.length === 0 || supportedExts.indexOf(ext) >= 0;
    const eligible: boolean = snapshot.autoSave && photoType !== null && extSupported && file.finalPath !== '';
    let kind: 'save' | 'pending' | 'skip' = 'skip';
    if (eligible) {
      kind = saveAllowed ? 'save' : 'pending';
    }
    const item: GallerySavePlanItem = {
      kind: kind,
      fileId: file.fileId,
      fileName: file.fileName,
      finalPath: file.finalPath,
      photoType: photoType !== null ? photoType : 'image',
      title: sanitizeGalleryTitle(file.fileName),
      keepCopy: snapshot.keepDownloadCopy
    };
    items.push(item);
  }
  return items;
}

/**
 * 权限三态判定（I2 状态机）：已授（活查询 granted）→granted／未授 ∧ 未请求标记→
 * not_requested（懒申请触发态）／未授 ∧ 已请求标记→denied（不重弹只引导）。
 */
export function galleryPermissionState(granted: boolean, requested: boolean): GalleryPermissionState {
  if (granted) {
    return 'granted';
  }
  return requested ? 'denied' : 'not_requested';
}

/**
 * 补存失败分档：权限类失败（201/permissionDenied）→保留 pending 下一前台
 * 再试；硬错误（文件损坏等）→清 pending 落定（手动兜底可再存），不每前台重试风暴。
 */
export function galleryPendingRetained(permissionDenied: boolean): boolean {
  return permissionDenied;
}