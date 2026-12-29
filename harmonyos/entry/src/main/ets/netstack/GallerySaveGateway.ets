/**
 * 机库网关（netstack 设备壳）：WRITE_IMAGEVIDEO 运行时授权（requestPermissionsFromUser
 * ＋in-flight 闸防并发双弹，ScreenshotWatcher 同形打点）＋checkAccessToken 活查询＋
 * 建资→URI→fd 分块流式拷贝（源路径直读，无沙箱约束，下载目录/沙箱源同可；
 * 64KB 分块读写、每 4MB 让出主线程，零全量 buffer，大视频不占 JS 内存不冻结 UI；
 * 新建资产/首开偶发 media 竞态 EPERM 重试环编排下沉 GallerySavePlan.runCreateOpenWithRetry
 * （设备操作注入，双失败位拆分 host 钉死），网关注入真实建资/开句柄/退避睡眠操作）
 * ＋getSupportedPhotoFormats 缓存。建资语境分立（createApiForContext 单源）：
 * save-button（SaveButton 安全组件短时授权令牌）→createAssetWithShortTermPermission
 * （PhotoCreationConfig 按 d.ts 契约：photoType/fileNameExtension/title，subtype 不传）；
 * persistent-permission（常驻 WRITE_IMAGEVIDEO）→普通 createAsset——语境错配在
 * media 库校验链被拒包装 401（普通 API 面向常驻权限语境）。设备壳
 * （photoAccessHelper/abilityAccessCtrl/fileIo kit）host 不测，编排流 host 钉死。
 * 只建资产，零 deleteAssets/零既有资产修改。
 */
import { common, abilityAccessCtrl, PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { GallerySaveFace, GallerySaveOutcome, GalleryPhotoType, GallerySaveContext,
  GalleryCreateApi, GalleryCreationConfig, CreateOpenOps, CreateOpenOutcome,
  runCreateOpenWithRetry, createApiForContext, galleryCreationConfigOf } from '../runtime/GallerySavePlan';

const WRITE_IMAGEVIDEO: Permissions = 'ohos.permission.WRITE_IMAGEVIDEO';

const COPY_CHUNK_BYTES: number = 64 * 1024;
const COPY_YIELD_CHUNKS: number = 64;

export class GallerySaveGateway implements GallerySaveFace {
  private context: common.UIAbilityContext;
  private log: (line: string) => void;
  private ensureInFlight: Promise<boolean> | null = null;
  private formatsCache: string[] | null = null;

  constructor(context: common.UIAbilityContext, log: (line: string) => void) {
    this.context = context;
    this.log = log;
  }

  /**
   * 运行时授权（in-flight 闸：并发调用共享同一请求 Promise，防多会话并发双弹框）；
   * 授权结果/是否弹框/失败原因如实打点（不静默降级）。请求后置标记由引擎编排承担。
   */
  ensurePermission(): Promise<boolean> {
    const inFlight: Promise<boolean> | null = this.ensureInFlight;
    if (inFlight !== null) {
      return inFlight;
    }
    const request: Promise<boolean> = this.requestWritePermission();
    this.ensureInFlight = request;
    request.then((): void => {
      this.ensureInFlight = null;
    }).catch((): void => {
      this.ensureInFlight = null;
    });
    return request;
  }

  private async requestWritePermission(): Promise<boolean> {
    const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    try {
      const result: PermissionRequestResult =
        await atManager.requestPermissionsFromUser(this.context, [WRITE_IMAGEVIDEO]);
      const auth: number = result.authResults.length > 0 ?
        result.authResults[0] : abilityAccessCtrl.GrantStatus.PERMISSION_DENIED;
      const dialogShown: string = result.dialogShownResults !== undefined && result.dialogShownResults.length > 0 ?
        `${result.dialogShownResults[0]}` : '未知';
      const errorReason: string = result.errorReasons !== undefined && result.errorReasons.length > 0 ?
        `${result.errorReasons[0]}` : '无';
      const granted: boolean = auth === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      this.log(`WRITE_IMAGEVIDEO 授权 auth=${auth} 弹框=${dialogShown} 原因=${errorReason} granted=${granted}`);
      return granted;
    } catch (err) {
      this.log(`WRITE_IMAGEVIDEO 申请异常: ${(err as Error).message}`);
      return false;
    }
  }

  /** checkAccessToken 活查询（覆盖设置页手动授权翻转）。 */
  async isGranted(): Promise<boolean> {
    const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    try {
      const status: abilityAccessCtrl.GrantStatus =
        await atManager.checkAccessToken(this.context.applicationInfo.accessTokenId, WRITE_IMAGEVIDEO);
      return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (err) {
      this.log(`WRITE_IMAGEVIDEO 活查询异常: ${(err as Error).message}`);
      return false;
    }
  }

  /**
   * 建资→URI→fd 分块流式拷贝：源路径直读（下载目录/沙箱终路径均可，建资无源
   * 约束）；64KB 分块读写、每 4MB 让出主线程，零全量 buffer；建资/首开偶发
   * media 竞态 EPERM，重试环编排下沉 GallerySavePlan.runCreateOpenWithRetry（拆两
   * 失败位有界退避骑过：建资本身 EPERM→重跑建资（重试无孤儿）；assetUri 已建而
   * openSync EPERM→仅重开句柄不重跑建资，孤儿零新增；退避 400ms×n；其余错误
   * 直抛）；失败 ok=false＋reason＋permissionDenied（201 供补存分档）。建资 API
   * 经 createApiForContext 语境单源选型注入重试环：save-button（短时授权令牌）
   * →createAssetWithShortTermPermission（配置经 galleryCreationConfigOf 净化
   * 单源）；persistent-permission（缺省）→普通 createAsset。
   */
  async saveToGallery(sourcePath: string, fileName: string, photoType: GalleryPhotoType,
    context: GallerySaveContext = 'persistent-permission'): Promise<GallerySaveOutcome> {
    const helper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(this.context);
    const type: photoAccessHelper.PhotoType = photoType === 'video' ?
      photoAccessHelper.PhotoType.VIDEO : photoAccessHelper.PhotoType.IMAGE;
    const config: GalleryCreationConfig = galleryCreationConfigOf(fileName, photoType);
    const api: GalleryCreateApi = createApiForContext(context);
    try {
      const ops: CreateOpenOps = {
        createAsset: (): Promise<string> => {
          if (api === 'createAssetWithShortTermPermission') {
            const creation: photoAccessHelper.PhotoCreationConfig = {
              photoType: type,
              fileNameExtension: config.fileNameExtension,
              title: config.title
            };
            return helper.createAssetWithShortTermPermission(creation);
          }
          return helper.createAsset(type, config.fileNameExtension, { title: config.title });
        },
        openFd: (assetUri: string): number => fs.openSync(assetUri, fs.OpenMode.READ_WRITE).fd,
        sleep: (ms: number): Promise<void> => new Promise<void>((resolve: () => void): void => {
          setTimeout(resolve, ms);
        })
      };
      const opened: CreateOpenOutcome = await runCreateOpenWithRetry(ops);
      const assetUri: string = opened.assetUri;
      const dstFd: number = opened.fd;
      try {
        const src: fs.File = fs.openSync(sourcePath, fs.OpenMode.READ_ONLY);
        try {
          const buf: ArrayBuffer = new ArrayBuffer(COPY_CHUNK_BYTES);
          let sinceYield: number = 0;
          while (true) {
            const n: number = fs.readSync(src.fd, buf);
            if (n <= 0) {
              break;
            }
            fs.writeSync(dstFd, buf, { length: n });
            sinceYield += 1;
            if (sinceYield >= COPY_YIELD_CHUNKS) {
              sinceYield = 0;
              await new Promise<void>((resolve: () => void): void => {
                setTimeout(resolve, 0);
              });
            }
          }
        } finally {
          try {
            fs.closeSync(src.fd);
          } catch (closeErr) {
            // 句柄关闭失败继续
          }
        }
      } finally {
        try {
          fs.closeSync(dstFd);
        } catch (closeErr) {
          // 句柄关闭失败继续
        }
      }
      this.log(`图库保存成功 ${fileName}（${api}）→ ${assetUri}`);
      const ok: GallerySaveOutcome = { ok: true, galleryUri: assetUri, reason: '', permissionDenied: false };
      return ok;
    } catch (err) {
      const code: number = (err as BusinessError).code ?? -1;
      const message: string = (err as Error).message;
      const permissionDenied: boolean = code === 201;
      this.log(`图库保存失败 ${fileName}（${api}）code=${code}: ${message}`);
      const failed: GallerySaveOutcome = { ok: false, galleryUri: '', reason: message, permissionDenied: permissionDenied };
      return failed;
    }
  }

  /** getSupportedPhotoFormats 缓存（image＋video 合并，小写无点扩展名）。 */
  async supportedFormats(): Promise<string[]> {
    const cached: string[] | null = this.formatsCache;
    if (cached !== null) {
      return cached;
    }
    const helper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(this.context);
    try {
      const imageFormats: string[] = await helper.getSupportedPhotoFormats(photoAccessHelper.PhotoType.IMAGE);
      const videoFormats: string[] = await helper.getSupportedPhotoFormats(photoAccessHelper.PhotoType.VIDEO);
      const combined: string[] = imageFormats.concat(videoFormats);
      this.formatsCache = combined;
      return combined;
    } catch (err) {
      this.log(`getSupportedPhotoFormats 异常: ${(err as Error).message}`);
      return [];
    }
  }
}