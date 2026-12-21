import { abilityAccessCtrl, common, PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { dataSharePredicates } from '@kit.ArkData';
import { PocLog } from '../PocLog';
import { POC_CLIPBOARD_MAX_BYTES, globMatch } from '../clipboard/PocClipboardRules';

const POC_READ_IMAGEVIDEO: Permissions = 'ohos.permission.READ_IMAGEVIDEO';

/**
 * 截图新鲜度窗：date_added 距当前超过此值的资产不视作「刚截的图」
 * （媒体库根订阅会收到历史资产变更，时间判定过滤存量）。
 */
export const POC_SCREENSHOT_FRESH_WINDOW_MS = 60000;
const POC_SCREENSHOT_NAME_PREFIX = 'screenshot';

export interface PocScreenshotHit {
  uri: string;
  displayName: string;
  size: number;
}

/**
 * 截图监视（MediaLibraryKit photoAccessHelper）：
 * - 订阅媒体库根 DefaultChangeUri.DEFAULT_PHOTO_URI + forChildUris=true
 *   （本 SDK AlbumSubtype 无 SCREENSHOT 专型，取媒体库根全量订阅，
 *   截图识别落在 DISPLAY_NAME 模式 + date_added 时间判定）；
 * - NOTIFY_ADD / NOTIFY_ALBUM_ADD_ASSET 触发逐 uri 查询
 *   DISPLAY_NAME/SIZE/DATE_ADDED_MS，命中后 glob 排除规则过滤 + 64MB 预检；
 * - 排除规则列表可增删（默认空=全发），glob 整名大小写不敏感；
 * - start() 前置主动申请 READ_IMAGEVIDEO（user_grant、ACL 受限开放），
 *   未授权不注册订阅；start()/stop() 对称，unRegisterChange 清理。
 * 通知粒度/延迟/后台限制运行时实测后置。
 */
export class PocScreenshotWatcher {
  private context: common.UIAbilityContext;
  private helper: photoAccessHelper.PhotoAccessHelper | null = null;
  private changeCallback: ((data: photoAccessHelper.ChangeData) => void) | null = null;
  private excludePatterns: string[] = [];
  private hitListener: ((hit: PocScreenshotHit) => void) | null = null;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  /**
   * 命中回调（PoC 自检台打点用；产品态接传输会话）。
   */
  setHitListener(listener: ((hit: PocScreenshotHit) => void) | null): void {
    this.hitListener = listener;
  }

  async start(): Promise<void> {
    if (this.changeCallback !== null) {
      PocLog.append('screenshot', '截图监视已在册，重复启动被拒');
      return;
    }
    const granted: boolean = await this.requestReadPermission();
    if (!granted) {
      PocLog.append('screenshot', 'READ_IMAGEVIDEO 未授权，截图监视不启动（资产查询依赖该权限）');
      return;
    }
    const helper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(this.context);
    this.helper = helper;
    const callback: (data: photoAccessHelper.ChangeData) => void = (data: photoAccessHelper.ChangeData): void => {
      this.onChange(data);
    };
    this.changeCallback = callback;
    helper.registerChange(photoAccessHelper.DefaultChangeUri.DEFAULT_PHOTO_URI, true, callback);
    PocLog.append('screenshot', `截图监视已启动 uri=${photoAccessHelper.DefaultChangeUri.DEFAULT_PHOTO_URI} forChildUris=true`);
  }

  stop(): void {
    const helper: photoAccessHelper.PhotoAccessHelper | null = this.helper;
    const callback: ((data: photoAccessHelper.ChangeData) => void) | null = this.changeCallback;
    if (helper !== null && callback !== null) {
      helper.unRegisterChange(photoAccessHelper.DefaultChangeUri.DEFAULT_PHOTO_URI, callback);
    }
    this.helper = null;
    this.changeCallback = null;
    PocLog.append('screenshot', '截图监视已停止（unRegisterChange 清理）');
  }

  isRunning(): boolean {
    return this.changeCallback !== null;
  }

  addExcludePattern(pattern: string): void {
    if (pattern === '' || this.excludePatterns.indexOf(pattern) >= 0) {
      return;
    }
    this.excludePatterns.push(pattern);
    PocLog.append('screenshot', `排除规则已添加 ${pattern}（共 ${this.excludePatterns.length} 条）`);
  }

  removeExcludePattern(pattern: string): void {
    const index: number = this.excludePatterns.indexOf(pattern);
    if (index >= 0) {
      this.excludePatterns.splice(index, 1);
      PocLog.append('screenshot', `排除规则已移除 ${pattern}（余 ${this.excludePatterns.length} 条）`);
    }
  }

  excludePatternSnapshot(): string[] {
    return this.excludePatterns.slice();
  }

  /**
   * 主动申请 READ_IMAGEVIDEO：user_grant 权限，requestPermissionsFromUser
   * 弹授权框；availableLevel=system_basic 且 ACL 受限（provisionEnable），
   * 签名 profile 缺 ACL 声明时系统可能不弹框直接回拒绝——授权结果/
   * 是否弹框/失败原因如实打点，不静默降级。
   */
  private async requestReadPermission(): Promise<boolean> {
    const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
    try {
      const result: PermissionRequestResult =
        await atManager.requestPermissionsFromUser(this.context, [POC_READ_IMAGEVIDEO]);
      const auth: number = result.authResults.length > 0 ?
        result.authResults[0] : abilityAccessCtrl.GrantStatus.PERMISSION_DENIED;
      const dialogShown: string = result.dialogShownResults !== undefined && result.dialogShownResults.length > 0 ?
        `${result.dialogShownResults[0]}` : '未知';
      const errorReason: string = result.errorReasons !== undefined && result.errorReasons.length > 0 ?
        `${result.errorReasons[0]}` : '无';
      const granted: boolean = auth === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      PocLog.append('screenshot',
        `READ_IMAGEVIDEO 授权 auth=${auth} 弹框=${dialogShown} 原因=${errorReason} granted=${granted}`);
      if (!granted) {
        PocLog.append('screenshot',
          'READ_IMAGEVIDEO 属 ACL 受限权限（system_basic）：用户拒绝或签名 profile 缺 ACL 声明均无法授予');
      }
      return granted;
    } catch (err) {
      PocLog.append('screenshot', `READ_IMAGEVIDEO 申请异常: ${(err as Error).message}`);
      return false;
    }
  }

  /**
   * 变更回调：只处理新增类通知；extraUris 优先（相册内新增文件），
   * 缺省回退 uris。异步查询失败统一打点不抛（回调内抛错无接收方）。
   */
  private onChange(data: photoAccessHelper.ChangeData): void {
    if (data.type !== photoAccessHelper.NotifyType.NOTIFY_ADD &&
      data.type !== photoAccessHelper.NotifyType.NOTIFY_ALBUM_ADD_ASSET) {
      return;
    }
    const uris: string[] = data.extraUris !== undefined && data.extraUris.length > 0 ? data.extraUris : data.uris;
    PocLog.append('screenshot', `媒体库新增通知 type=${data.type} uris=${uris.length}`);
    for (const uri of uris) {
      this.inspectUri(uri).catch((err: Error) => {
        PocLog.append('screenshot', `资产查询失败 ${uri}: ${err.message}`);
      });
    }
  }

  /**
   * 逐 uri 查询判定：DISPLAY_NAME 前缀 screenshot（大小写不敏感）+
   * date_added 新鲜度窗 → glob 排除过滤 → 64MB 预检 → 命中打点+回调。
   */
  private async inspectUri(uri: string): Promise<void> {
    const helper: photoAccessHelper.PhotoAccessHelper | null = this.helper;
    if (helper === null) {
      return;
    }
    const predicates: dataSharePredicates.DataSharePredicates = new dataSharePredicates.DataSharePredicates();
    predicates.equalTo(photoAccessHelper.PhotoKeys.URI, uri);
    const options: photoAccessHelper.FetchOptions = {
      fetchColumns: [
        photoAccessHelper.PhotoKeys.DISPLAY_NAME,
        photoAccessHelper.PhotoKeys.SIZE,
        photoAccessHelper.PhotoKeys.DATE_ADDED_MS
      ],
      predicates: predicates
    };
    const result: photoAccessHelper.FetchResult<photoAccessHelper.PhotoAsset> = await helper.getAssets(options);
    try {
      if (result.getCount() <= 0) {
        PocLog.append('screenshot', `资产未入库 ${uri}`);
        return;
      }
      const asset: photoAccessHelper.PhotoAsset = await result.getFirstObject();
      const displayName: string = `${asset.get(photoAccessHelper.PhotoKeys.DISPLAY_NAME)}`;
      const size: number = Number(asset.get(photoAccessHelper.PhotoKeys.SIZE));
      const dateAddedMs: number = Number(asset.get(photoAccessHelper.PhotoKeys.DATE_ADDED_MS));
      if (!this.isScreenshotCandidate(displayName, dateAddedMs)) {
        return;
      }
      for (const pattern of this.excludePatterns) {
        if (globMatch(pattern, displayName)) {
          PocLog.append('screenshot', `命中排除规则 ${pattern}：${displayName}`);
          return;
        }
      }
      if (!Number.isFinite(size) || size > POC_CLIPBOARD_MAX_BYTES) {
        PocLog.append('screenshot', `截图超 64MB 预检拒发：${displayName} size=${size}`);
        return;
      }
      PocLog.append('screenshot', `截图命中 ${displayName} size=${size} uri=${uri}`);
      const listener: ((hit: PocScreenshotHit) => void) | null = this.hitListener;
      if (listener !== null) {
        const hit: PocScreenshotHit = { uri: uri, displayName: displayName, size: size };
        listener(hit);
      }
    } finally {
      result.close();
    }
  }

  /**
   * 截图候选判定：文件名 screenshot 前缀（系统截图命名形态）+
   * date_added 落在新鲜度窗内（date_added_ms 缺失时以 0 计=不新鲜，
   * 粒度/延迟实测后置校准）。
   */
  private isScreenshotCandidate(displayName: string, dateAddedMs: number): boolean {
    if (!displayName.toLowerCase().startsWith(POC_SCREENSHOT_NAME_PREFIX)) {
      return false;
    }
    const ageMs: number = Date.now() - dateAddedMs;
    return ageMs >= 0 && ageMs <= POC_SCREENSHOT_FRESH_WINDOW_MS;
  }
}
