import { describe, it, expect } from '@ohos/hypium';
import { planGallerySaves, GallerySavePlanItem, GallerySessionSnapshot, sanitizeGalleryTitle,
  galleryPermissionState, galleryPendingRetained, photoTypeOfMime, extensionOf,
  runCreateOpenWithRetry, CreateOpenOps, CreateOpenOutcome, CREATE_OPEN_ATTEMPTS, CREATE_OPEN_BACKOFF_MS,
  createApiForContext, galleryCreationConfigOf, GalleryCreationConfig } from '../main/ets/runtime/GallerySavePlan';
import { initialCleanupState, withSinkSettled, withCleanupIntent, cleanupReady,
  BatchCleanupState, CleanupIntent, GALLERY_CLEANUP_TIMEOUT_MS } from '../main/ets/runtime/GalleryCleanupGate';
import { badgeDomain, galleryBadge, MEDIA_URI_PREFIX } from '../main/ets/ui/viewmodel/DoneBadge';
import { SavedFileSummary } from '../main/ets/policy/IncomingTransferHandler';
import { FileMetadata, makeFileMetadata } from '../main/ets/core/transfer/ProtocolMessages';

function snapshotOf(autoSave: boolean, keepCopy: boolean): GallerySessionSnapshot {
  const s: GallerySessionSnapshot = { autoSave: autoSave, keepDownloadCopy: keepCopy };
  return s;
}

function savedOf(fileId: string, fileName: string, finalPath: string): SavedFileSummary {
  const s: SavedFileSummary = { fileId: fileId, fileName: fileName, finalPath: finalPath, size: 10, sha256Hex: 'aa' };
  return s;
}

function metaOf(id: string, fileName: string, fileType: string): FileMetadata {
  return makeFileMetadata(id, fileName, 10, fileType, null, null);
}

const IMAGE_EXTS: string[] = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'heic', 'mp4', 'mov'];

function kindsOf(items: GallerySavePlanItem[]): string[] {
  const out: string[] = [];
  for (const item of items) {
    out.push(item.kind);
  }
  return out;
}

/** BusinessError 兼容测试形（code 携行——重试分档判定注入用）。 */
class CodedStubError extends Error {
  code: number;

  constructor(code: number, message: string) {
    super(message);
    this.code = code;
  }
}

/**
 * createAsset/首开重试环双失败位注入 fake：建资/开句柄/退避全计数，建资成功
 * 落 createdAssets（媒体库资产净增＝孤儿面），openTargetUris 记录每次开句柄
 * 目标（开位重试不重建资产的凭证）。
 */
class CreateOpenRecorder implements CreateOpenOps {
  createCalls: number = 0;
  openCalls: number = 0;
  createdAssets: string[] = [];
  openTargetUris: string[] = [];
  sleeps: number[] = [];
  createEpermTimes: number = 0;
  openEpermTimes: number = 0;
  createHardCode: number = 0;
  openHardCode: number = 0;

  async createAsset(): Promise<string> {
    this.createCalls += 1;
    if (this.createCalls <= this.createEpermTimes) {
      throw new CodedStubError(13900001, 'create_asset_eperm');
    }
    if (this.createHardCode > 0 && this.createCalls === 1) {
      throw new CodedStubError(this.createHardCode, 'create_asset_hard');
    }
    const uri: string = `file://media/Photo/${this.createdAssets.length + 1}/a.png`;
    this.createdAssets.push(uri);
    return uri;
  }

  openFd(assetUri: string): number {
    this.openCalls += 1;
    this.openTargetUris.push(assetUri);
    if (this.openCalls <= this.openEpermTimes) {
      throw new CodedStubError(13900001, 'open_fd_eperm');
    }
    if (this.openHardCode > 0 && this.openCalls === 1) {
      throw new CodedStubError(this.openHardCode, 'open_fd_hard');
    }
    return 7;
  }

  async sleep(ms: number): Promise<void> {
    this.sleeps.push(ms);
  }
}

/**
 * 图库落地 host 断言面：planGallerySaves 三分档（快照开关/授权/格式/沙箱态/空路径）＋
 * title 净化＋权限三态＋补存失败分档＋建资语境选型矩阵（save-button 短时授权→
 * createAssetWithShortTermPermission／persistent-permission→普通 createAsset，
 * 语境错配即 401 根因）＋PhotoCreationConfig 构造契约（title/fileNameExtension/
 * photoType 三字段净化单源）＋计数闸纯函数（双落定放行/单落定
 * 不放行/无清理意向零闸）＋badgeDomain 四态（media URI 前缀/存量三态回归）＋galleryBadge
 * 三态＋createAsset/首开重试环双失败位注入（createAsset-EPERM 重跑建资/开位 EPERM
 * 仅重开不重建孤儿零新增/非 EPERM 直抛/退避线性放大）。引擎编排流（sink/清理/补存/
 * 手动）钉在 EngineRuntime.test 图库族。
 */
export default function gallerySaveTest() {
  describe('GallerySaveTest', () => {
    it('plan_grantedMediaSave', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'a.png', '/dl/a.png')];
      const files: FileMetadata[] = [metaOf('f1', 'a.png', 'image/png')];
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, true), true, IMAGE_EXTS);
      expect(items.length).assertEqual(1);
      expect(items[0].kind).assertEqual('save');
      expect(items[0].photoType).assertEqual('image');
      expect(items[0].title).assertEqual('a');
      expect(items[0].keepCopy).assertTrue();
    });

    it('plan_notGrantedPendingCarriesSnapshot', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'a.png', '/dl/a.png')];
      const files: FileMetadata[] = [metaOf('f1', 'a.png', 'image/png')];
      // 未授（saveAllowed=false）→pending，携 keepCopy 快照（关态）
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, false), false, IMAGE_EXTS);
      expect(items[0].kind).assertEqual('pending');
      expect(items[0].keepCopy).assertFalse();
    });

    it('plan_autoSaveOffSkip', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'a.png', '/dl/a.png')];
      const files: FileMetadata[] = [metaOf('f1', 'a.png', 'image/png')];
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(false, true), true, IMAGE_EXTS);
      expect(items[0].kind).assertEqual('skip');
    });

    it('plan_nonMediaSkip', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'a.pdf', '/dl/a.pdf'), savedOf('f2', 'b.txt', '/dl/b.txt')];
      const files: FileMetadata[] = [metaOf('f1', 'a.pdf', 'application/pdf'), metaOf('f2', 'b.txt', 'text/plain')];
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, true), true, IMAGE_EXTS);
      expect(kindsOf(items)).assertContain('skip');
      expect(items[0].kind).assertEqual('skip');
      expect(items[1].kind).assertEqual('skip');
    });

    it('plan_unsupportedExtSkip', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'a.xyz', '/dl/a.xyz')];
      const files: FileMetadata[] = [metaOf('f1', 'a.xyz', 'image/xyz')];
      // image/* 但扩展名不在支持清单→skip（格式门控）
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, true), true, IMAGE_EXTS);
      expect(items[0].kind).assertEqual('skip');
    });

    it('plan_emptySupportedExtsNoFormatGate', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'a.png', '/dl/a.png')];
      const files: FileMetadata[] = [metaOf('f1', 'a.png', 'image/png')];
      // 支持清单空（未取到）不作格式闸→save
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, true), true, []);
      expect(items[0].kind).assertEqual('save');
    });

    it('plan_emptyPathSkip', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'a.png', '')];
      const files: FileMetadata[] = [metaOf('f1', 'a.png', 'image/png')];
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, true), true, IMAGE_EXTS);
      expect(items[0].kind).assertEqual('skip');
    });

    it('plan_videoAndSandboxSource', 0, () => {
      const saved: SavedFileSummary[] = [savedOf('f1', 'clip.mp4', '/sandbox/clip.mp4'), savedOf('f2', 'b.mov', '/dl/b.mov')];
      const files: FileMetadata[] = [metaOf('f1', 'clip.mp4', 'video/mp4'), metaOf('f2', 'b.mov', 'video/quicktime')];
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, true), true, IMAGE_EXTS);
      expect(items[0].kind).assertEqual('save');
      expect(items[0].photoType).assertEqual('video');
      expect(items[1].kind).assertEqual('save');
      expect(items[1].photoType).assertEqual('video');
    });

    it('plan_mixedBatchThreeWay', 0, () => {
      const saved: SavedFileSummary[] = [
        savedOf('f1', 'a.png', '/dl/a.png'),
        savedOf('f2', 'b.pdf', '/dl/b.pdf'),
        savedOf('f3', 'c.jpg', '/dl/c.jpg')
      ];
      const files: FileMetadata[] = [
        metaOf('f1', 'a.png', 'image/png'),
        metaOf('f2', 'b.pdf', 'application/pdf'),
        metaOf('f3', 'c.jpg', 'image/jpeg')
      ];
      // 未授：媒体→pending，非媒体→skip
      const items: GallerySavePlanItem[] = planGallerySaves(saved, files, snapshotOf(true, true), false, IMAGE_EXTS);
      expect(kindsOf(items)).assertContain('pending');
      expect(kindsOf(items)).assertContain('skip');
      expect(items[0].kind).assertEqual('pending');
      expect(items[1].kind).assertEqual('skip');
      expect(items[2].kind).assertEqual('pending');
    });

    it('sanitize_titleStripsExtAndIllegalChars', 0, () => {
      expect(sanitizeGalleryTitle('photo.png')).assertEqual('photo');
      expect(sanitizeGalleryTitle('a/b\\c:d*e?f"g\'h`i<j>k|l{m}n[o]p.jpg')).assertEqual('abcdefghijklmnop');
      // 净化后空回落 AirLane
      expect(sanitizeGalleryTitle('***.png')).assertEqual('AirLane');
      expect(sanitizeGalleryTitle('.png')).assertEqual('AirLane');
    });

    it('sanitize_titleClampsLength', 0, () => {
      let long: string = '';
      for (let i = 0; i < 300; i++) {
        long += 'x';
      }
      const title: string = sanitizeGalleryTitle(long + '.png');
      expect(title.length).assertEqual(200);
    });

    it('createApiForContext_permissionContextMatrix', 0, () => {
      // 语境→建资 API 选型单源：save-button（SaveButton 安全组件短时授权令牌语境）
      // →createAssetWithShortTermPermission；persistent-permission（常驻
      // WRITE_IMAGEVIDEO 权限语境）→普通 createAsset——语境错配在 media 库校验链
      // 被拒包装 401（根因），选型翻转即回归
      expect(createApiForContext('save-button')).assertEqual('createAssetWithShortTermPermission');
      expect(createApiForContext('persistent-permission')).assertEqual('createAsset');
    });

    it('galleryCreationConfigOf_photoCreationConfigContract', 0, () => {
      // PhotoCreationConfig 构造契约（d.ts 镜像）：title＝sanitizeGalleryTitle 单源
      // （剔扩展名＋非法字符）/fileNameExtension＝extensionOf 单源（小写无点）/
      // photoType 二值透传；subtype 不在构造面（短时授权路径仅 DEFAULT 可存）
      const png: GalleryCreationConfig = galleryCreationConfigOf('a.png', 'image');
      expect(png.title).assertEqual('a');
      expect(png.fileNameExtension).assertEqual('png');
      expect(png.photoType).assertEqual('image');
      // 大写扩展名→小写；title 非法字符剔除
      const movie: GalleryCreationConfig = galleryCreationConfigOf('VID_2026?.MOV', 'video');
      expect(movie.title).assertEqual('VID_2026');
      expect(movie.fileNameExtension).assertEqual('mov');
      expect(movie.photoType).assertEqual('video');
      // title 净化后空回落 AirLane；无扩展名→''（平台对不支持格式报错回落）
      const bare: GalleryCreationConfig = galleryCreationConfigOf('???', 'image');
      expect(bare.title).assertEqual('AirLane');
      expect(bare.fileNameExtension).assertEqual('');
      // 与 sanitizeGalleryTitle/extensionOf 单源同值（复用非二写）
      const derived: GalleryCreationConfig = galleryCreationConfigOf('x:y*.jpeg', 'image');
      expect(derived.title).assertEqual(sanitizeGalleryTitle('x:y*.jpeg'));
      expect(derived.fileNameExtension).assertEqual(extensionOf('x:y*.jpeg'));
    });

    it('permissionState_threeWay', 0, () => {
      expect(galleryPermissionState(true, false)).assertEqual('granted');
      expect(galleryPermissionState(true, true)).assertEqual('granted');
      expect(galleryPermissionState(false, false)).assertEqual('not_requested');
      expect(galleryPermissionState(false, true)).assertEqual('denied');
    });

    it('pendingRetention_permissionKeptHardCleared', 0, () => {
      // 权限类失败保留 pending；硬错误清 pending
      expect(galleryPendingRetained(true)).assertTrue();
      expect(galleryPendingRetained(false)).assertFalse();
    });

    it('photoTypeAndExtension', 0, () => {
      expect(photoTypeOfMime('image/png')).assertEqual('image');
      expect(photoTypeOfMime('video/mp4')).assertEqual('video');
      expect(photoTypeOfMime('application/pdf')).assertNull();
      expect(photoTypeOfMime('')).assertNull();
      expect(extensionOf('a.PNG')).assertEqual('png');
      expect(extensionOf('noext')).assertEqual('');
    });

    it('cleanupGate_doubleSettledReleases', 0, () => {
      let state: BatchCleanupState = initialCleanupState();
      const intent: CleanupIntent = { finalPath: '/dl/a.png', galleryUri: 'file://media/Photo/1/a.png' };
      state = withCleanupIntent(state, intent);
      state = withSinkSettled(state, 'gallery');
      expect(cleanupReady(state)).assertFalse();
      state = withSinkSettled(state, 'clipboard');
      expect(cleanupReady(state)).assertTrue();
      expect(state.intents.length).assertEqual(1);
    });

    it('cleanupGate_singleSettledHolds', 0, () => {
      let state: BatchCleanupState = initialCleanupState();
      state = withCleanupIntent(state, { finalPath: '/dl/a.png', galleryUri: 'file://media/Photo/1/a.png' });
      state = withSinkSettled(state, 'clipboard');
      expect(cleanupReady(state)).assertFalse();
    });

    it('cleanupGate_noIntentZeroGate', 0, () => {
      let state: BatchCleanupState = initialCleanupState();
      state = withSinkSettled(state, 'clipboard');
      state = withSinkSettled(state, 'gallery');
      // 双落定但零意向→不放行（零闸开销）
      expect(cleanupReady(state)).assertFalse();
      expect(state.intents.length).assertEqual(0);
    });

    it('cleanupGate_settledIdempotentAndPure', 0, () => {
      const base: BatchCleanupState = initialCleanupState();
      const next: BatchCleanupState = withSinkSettled(base, 'gallery');
      // 纯函数不改入参
      expect(base.gallerySettled).assertFalse();
      expect(next.gallerySettled).assertTrue();
      const again: BatchCleanupState = withSinkSettled(next, 'gallery');
      expect(again.gallerySettled).assertTrue();
      expect(GALLERY_CLEANUP_TIMEOUT_MS).assertEqual(30000);
    });

    it('badgeDomain_fourState', 0, () => {
      // media URI 前缀→gallery（优先于公共根判定）
      expect(badgeDomain('file://media/Photo/1/a.png', '/storage/dl')).assertEqual('gallery');
      // 存量三态回归
      expect(badgeDomain('/storage/dl/a.png', '/storage/dl')).assertEqual('public');
      expect(badgeDomain('/sandbox/a.png', '/storage/dl')).assertEqual('sandbox');
      expect(badgeDomain('/sandbox/a.png', '')).assertEqual('sandbox');
      expect(badgeDomain('', '/storage/dl')).assertEqual('none');
      // media URI 永不匹配公共根（置前判定）
      expect(badgeDomain(MEDIA_URI_PREFIX + 'Photo/2/b.jpg', '')).assertEqual('gallery');
    });

    it('galleryBadge_threeState', 0, () => {
      expect(galleryBadge('file://media/Photo/1/a.png', true)).assertEqual('saved');
      expect(galleryBadge('file://media/Photo/1/a.png', false)).assertEqual('saved');
      expect(galleryBadge('', true)).assertEqual('manual');
      expect(galleryBadge('', false)).assertEqual('none');
    });

    it('retry_constantsPinned', 0, () => {
      // 总预算 3＋退避基值 400ms（×attempt 线性放大）口径钉死
      expect(CREATE_OPEN_ATTEMPTS).assertEqual(3);
      expect(CREATE_OPEN_BACKOFF_MS).assertEqual(400);
    });

    it('retry_createEpermRetriedToSuccess', 0, async () => {
      // createAsset 位 EPERM×2 后第 3 次成功：重跑建资 3 次骑过（建资失败无产物，
      // 重试无孤儿——资产净增仅成功那 1 次），退避 400/800 线性放大
      const rec: CreateOpenRecorder = new CreateOpenRecorder();
      rec.createEpermTimes = 2;
      const outcome: CreateOpenOutcome = await runCreateOpenWithRetry(rec);
      expect(rec.createCalls).assertEqual(3);
      expect(rec.openCalls).assertEqual(1);
      expect(rec.createdAssets.length).assertEqual(1);
      expect(outcome.assetUri).assertEqual(rec.createdAssets[0]);
      expect(outcome.fd).assertEqual(7);
      expect(rec.sleeps.length).assertEqual(2);
      expect(rec.sleeps[0]).assertEqual(400);
      expect(rec.sleeps[1]).assertEqual(800);
    });

    it('retry_openEpermExhaustedNoRecreateOrphan', 0, async () => {
      // 开位 EPERM×3 耗尽直抛：**仅重试 openFd，createAsset 零重跑**——资产净增
      // 1（首次建资），孤儿零新增；每次开句柄目标同为该已建资产 URI
      const rec: CreateOpenRecorder = new CreateOpenRecorder();
      rec.openEpermTimes = 3;
      let caught: Error | null = null;
      try {
        await runCreateOpenWithRetry(rec);
      } catch (err) {
        caught = err as Error;
      }
      expect(caught !== null).assertTrue();
      expect((caught as CodedStubError).code).assertEqual(13900001);
      expect(rec.createCalls).assertEqual(1);
      expect(rec.openCalls).assertEqual(3);
      expect(rec.createdAssets.length).assertEqual(1);
      expect(rec.openTargetUris.length).assertEqual(3);
      expect(rec.openTargetUris[0]).assertEqual(rec.createdAssets[0]);
      expect(rec.openTargetUris[2]).assertEqual(rec.createdAssets[0]);
      expect(rec.sleeps.length).assertEqual(2);
      expect(rec.sleeps[0]).assertEqual(400);
      expect(rec.sleeps[1]).assertEqual(800);
    });

    it('retry_openTransientEpermRecovers', 0, async () => {
      // 开位瞬时 EPERM（首次失败二次成功）：同一资产重开句柄即恢复，建资 1 次
      const rec: CreateOpenRecorder = new CreateOpenRecorder();
      rec.openEpermTimes = 1;
      const outcome: CreateOpenOutcome = await runCreateOpenWithRetry(rec);
      expect(rec.createCalls).assertEqual(1);
      expect(rec.openCalls).assertEqual(2);
      expect(rec.createdAssets.length).assertEqual(1);
      expect(outcome.assetUri).assertEqual(rec.createdAssets[0]);
      expect(outcome.fd).assertEqual(7);
      expect(rec.sleeps.length).assertEqual(1);
      expect(rec.sleeps[0]).assertEqual(400);
    });

    it('retry_nonEpermCreateFailsFast', 0, async () => {
      // createAsset 位非 EPERM（如模拟器限库 14000011）不重试直抛，零开句柄零退避
      const rec: CreateOpenRecorder = new CreateOpenRecorder();
      rec.createHardCode = 14000011;
      let caught: Error | null = null;
      try {
        await runCreateOpenWithRetry(rec);
      } catch (err) {
        caught = err as Error;
      }
      expect(caught !== null).assertTrue();
      expect((caught as CodedStubError).code).assertEqual(14000011);
      expect(rec.createCalls).assertEqual(1);
      expect(rec.openCalls).assertEqual(0);
      expect(rec.createdAssets.length).assertEqual(0);
      expect(rec.sleeps.length).assertEqual(0);
    });

    it('retry_nonEpermOpenFailsFast', 0, async () => {
      // 开位非 EPERM（13900002）不重试直抛（资产已建不重建，留库手动兜底）
      const rec: CreateOpenRecorder = new CreateOpenRecorder();
      rec.openHardCode = 13900002;
      let caught: Error | null = null;
      try {
        await runCreateOpenWithRetry(rec);
      } catch (err) {
        caught = err as Error;
      }
      expect(caught !== null).assertTrue();
      expect((caught as CodedStubError).code).assertEqual(13900002);
      expect(rec.createCalls).assertEqual(1);
      expect(rec.openCalls).assertEqual(1);
      expect(rec.createdAssets.length).assertEqual(1);
      expect(rec.sleeps.length).assertEqual(0);
    });
  });
}
