/**
 * 截图监视设备壳（netstack，PocScreenshotWatcher 转正）：媒体库根订阅
 * （DEFAULT_PHOTO_URI + forChildUris=true，本 SDK AlbumSubtype 无 SCREENSHOT
 * 专型，截图识别落在 DISPLAY_NAME 模式 + date_added 时间判定）+
 * NOTIFY_ADD/NOTIFY_ALBUM_ADD_ASSET 新增类通知（extraUris 优先 uris 兜底）+
 * 逐 uri 资产查询（DISPLAY_NAME/SIZE/DATE_ADDED_MS）。候选判定消费
 * runtime/ScreenshotRules 纯函数单源（isScreenshotCandidate 注入 now；
 * 排除规则读设置闭包现势——规则表变化即时生效；64MB 预检）。命中回调
 * hitListener（装配侧路由自动发送），排除命中回调 skipListener 携命中规则
 * （装配侧路由入史一笔活动）。start() 前置主动申请 READ_IMAGEVIDEO
 * （user_grant、ACL 受限开放），未授权不注册订阅如实打点。
 * 三未知（通知粒度/延迟/后台限制）+ 华为条文真机实测挂起；
 * 设备壳（photoAccessHelper/abilityAccessCtrl kit）host 不测。
 */
import { abilityAccessCtrl, common, PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { dataSharePredicates } from '@kit.ArkData';
import { CLIPBOARD_MAX_BYTES, globMatch } from '../runtime/ClipboardRules';
import { isScreenshotCandidate, matchesExcludeRules } from '../runtime/ScreenshotRules';
import { SettingsSnapshot } from '../runtime/Snapshot';

const READ_IMAGEVIDEO: Permissions = 'ohos.permission.READ_IMAGEVIDEO';

/** 截图命中载荷（媒体库 URI + 显示名 + 字节大小——自动发送单文件 spec 数据源）。 */
export interface ScreenshotHit {
  uri: string;
  displayName: string;
  size: number;
}

/** 截图监视设备接口（引擎 EngineParts.screenshot 件面消费）。 */
export interface ScreenshotWatchFace {
  start(): Promise<void>;
  stop(): void;
  isRunning(): boolean;
  setHitListener(listener: ((hit: ScreenshotHit) => void) | null): void;
  setSkipListener(listener: ((hit: ScreenshotHit, pattern: string) => void) | null): void;
}

export class ScreenshotWatcher implements ScreenshotWatchFace {
  private context: common.UIAbilityContext;
  private settingsOf: () => SettingsSnapshot;
  private clock: () => number;
  private log: (line: string) => void;
  private helper: photoAccessHelper.PhotoAccessHelper | null = null;
  private changeCallback: ((data: photoAccessHelper.ChangeData) => void) | null = null;
  private hitListener: ((hit: ScreenshotHit) => void) | null = null;
  private skipListener: ((hit: ScreenshotHit, pattern: string) => void) | null = null;

  constructor(context: common.UIAbilityContext, settingsOf: () => SettingsSnapshot,
    clock: (() => number) | null, log: (line: string) => void) {
    this.context = context;
    this.settingsOf = settingsOf;
    this.clock = clock !== null ? clock : (): number => Date.now();
    this.log = log;
  }

  setHitListener(listener: ((hit: ScreenshotHit) => void) | null): void {
    this.hitListener = listener;
  }

  setSkipListener(listener: ((hit: ScreenshotHit, pattern: string) => void) | null): void {
    this.skipListener = listener;
  }

  /**
   * 启动：READ_IMAGEVIDEO 授权前置（未授权不注册订阅如实打点——授权链
   * ACL 受限形态挂真机）；重复启动拒绝幂等。
   */
  async start(): Promise<void> {
    if (this.changeCallback !== null) {
      this.log('截图监视已在册，重复启动被拒');
      return;
    }
    const granted: boolean = await this.requestReadPermission();
    if (!granted) {
      this.log('READ_IMAGEVIDEO 未授权，截图监视不启动（资产查询依赖该权限）');
      return;
    }
    const helper: photoAccessHelper.PhotoAccessHelper = photoAccessHelper.getPhotoAccessHelper(this.context);
    this.helper = helper;
    const callback: (data: photoAccessHelper.ChangeData) => void = (data: photoAccessHelper.ChangeData): void => {
      this.onChange(data);
    };
    this.changeCallback = callback;
    helper.registerChange(photoAccessHelper.DefaultChangeUri.DEFAULT_PHOTO_URI, true, callback);
    this.log(`截图监视已启动 uri=${photoAccessHelper.DefaultChangeUri.DEFAULT_PHOTO_URI} forChildUris=true`);
  }

  stop(): void {
    const helper: photoAccessHelper.PhotoAccessHelper | null = this.helper;
    const callback: ((data: photoAccessHelper.ChangeData) => void) | null = this.changeCallback;
    if (helper !== null && callback !== null) {
      helper.unRegisterChange(photoAccessHelper.DefaultChangeUri.DEFAULT_PHOTO_URI, callback);
    }
    this.helper = null;
    this.changeCallback = null;
    this.log('截图监视已停止（unRegisterChange 清理）');
  }

  isRunning(): boolean {
    return this.changeCallback !== null;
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
        await atManager.requestPermissionsFromUser(this.context, [READ_IMAGEVIDEO]);
      const auth: number = result.authResults.length > 0 ?
        result.authResults[0] : abilityAccessCtrl.GrantStatus.PERMISSION_DENIED;
      const dialogShown: string = result.dialogShownResults !== undefined && result.dialogShownResults.length > 0 ?
        `${result.dialogShownResults[0]}` : '未知';
      const errorReason: string = result.errorReasons !== undefined && result.errorReasons.length > 0 ?
        `${result.errorReasons[0]}` : '无';
      const granted: boolean = auth === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      this.log(`READ_IMAGEVIDEO 授权 auth=${auth} 弹框=${dialogShown} 原因=${errorReason} granted=${granted}`);
      if (!granted) {
        this.log('READ_IMAGEVIDEO 属 ACL 受限权限（system_basic）：用户拒绝或签名 profile 缺 ACL 声明均无法授予');
      }
      return granted;
    } catch (err) {
      this.log(`READ_IMAGEVIDEO 申请异常: ${(err as Error).message}`);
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
    this.log(`媒体库新增通知 type=${data.type} uris=${uris.length}`);
    for (const uri of uris) {
      this.inspectUri(uri).catch((err: Error): void => {
        this.log(`资产查询失败 ${uri}: ${err.message}`);
      });
    }
  }

  /**
   * 逐 uri 查询判定：候选判定（前缀+新鲜度窗，now 注入时钟）→排除规则
   * （设置闭包现势）命中走 skipListener 携首个命中规则→64MB 预检→
   * 命中走 hitListener。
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
        this.log(`资产未入库 ${uri}`);
        return;
      }
      const asset: photoAccessHelper.PhotoAsset = await result.getFirstObject();
      const displayName: string = `${asset.get(photoAccessHelper.PhotoKeys.DISPLAY_NAME)}`;
      const size: number = Number(asset.get(photoAccessHelper.PhotoKeys.SIZE));
      const dateAddedMs: number = Number(asset.get(photoAccessHelper.PhotoKeys.DATE_ADDED_MS));
      if (!isScreenshotCandidate(displayName, dateAddedMs, this.clock())) {
        return;
      }
      const hit: ScreenshotHit = { uri: uri, displayName: displayName, size: size };
      const rules: string[] = this.settingsOf().screenshotRules ?? [];
      if (matchesExcludeRules(rules, displayName)) {
        let pattern: string = '';
        for (const rule of rules) {
          if (globMatch(rule, displayName)) {
            pattern = rule;
            break;
          }
        }
        this.log(`命中排除规则 ${pattern}：${displayName}`);
        const skip: ((hit: ScreenshotHit, pattern: string) => void) | null = this.skipListener;
        if (skip !== null) {
          skip(hit, pattern);
        }
        return;
      }
      if (!Number.isFinite(size) || size > CLIPBOARD_MAX_BYTES) {
        this.log(`截图超 64MB 预检拒发：${displayName} size=${size}`);
        return;
      }
      this.log(`截图命中 ${displayName} size=${size} uri=${uri}`);
      const listener: ((hit: ScreenshotHit) => void) | null = this.hitListener;
      if (listener !== null) {
        listener(hit);
      }
    } finally {
      result.close();
    }
  }
}