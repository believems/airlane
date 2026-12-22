/**
 * 通知网关（NotificationKit 生产形态，PocNotify 语义转正）：三场景——接收请求
 * 可操作通知（接受/拒绝动作钮，WantAgent 携回链参数拉起决策）/传输结果通知
 * （三终态，点击定位历史）/常驻「AirLane 运行中」（isOngoing+isUnremovable，
 * 固定 id 重复 publish 原地更新）。授权链 requestEnableNotification+
 * isNotificationEnabled，拒绝后 openNotificationSettings 引导。
 * 场景判定 noticeScenario 纯函数（terminalState×foreground，host 钉死）：
 * 前台态传输结果由 S05/S06/S07 页面本体呈现（A 稿 5.7），系统通知仅后台态。
 * 命令式取串经 LocaleText（随应用偏好语言）；日志经注入回调（netstack 零
 * PocLog 直依）。PIN 值永不入通知文案（Constraint 3）。
 */
import { notificationManager } from '@kit.NotificationKit';
import { common, wantAgent, Want, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { IncomingRequest } from '../policy/IncomingTransferHandler';
import { WANT_ROUTE_KEY } from '../ui/viewmodel/NavParams';
import { localeString, localeStringFormat } from '../ui/theme/LocaleText';

export const NOTIFY_ID_PERSISTENT = 9101;
export const NOTIFY_ID_RESULT = 9102;
export const NOTIFY_ID_INCOMING = 9103;
const ENTRY_ABILITY = 'EntryAbility';

/** 通知形态四值：suppress=不发布（前台页面本体呈现/非终态）；三终态各映射结果通知。 */
export type NoticeScenario = 'suppress' | 'completed' | 'failed' | 'cancelled';

/**
 * 通知场景映射单源：前台态恒 suppress（传输结果呈现走页面本体）；后台态三终态
 * 映射对应结果通知场景；非终态/未知态恒 suppress（结果通知只在终态发一次）。
 */
export function noticeScenario(terminalState: string, foreground: boolean): NoticeScenario {
  if (foreground) {
    return 'suppress';
  }
  if (terminalState === 'completed' || terminalState === 'failed' || terminalState === 'cancelled') {
    return terminalState;
  }
  return 'suppress';
}

export class NotifyGateway {
  private context: common.UIAbilityContext;
  private log: (line: string) => void;

  constructor(context: common.UIAbilityContext, log: (line: string) => void) {
    this.context = context;
    this.log = log;
  }

  /**
   * 授权链：requestEnableNotification 拉起系统授权弹窗→isNotificationEnabled
   * 回执；未授权（含拒绝）openNotificationSettings 引导系统设置通知面。
   */
  async ensurePermission(): Promise<boolean> {
    try {
      await notificationManager.requestEnableNotification(this.context);
    } catch (err) {
      this.log(`通知授权请求被拒: ${(err as BusinessError).message}`);
    }
    const enabled: boolean = await notificationManager.isNotificationEnabled();
    if (!enabled) {
      notificationManager.openNotificationSettings(this.context).catch((settingsErr: BusinessError): void => {
        this.log(`通知设置引导失败: ${settingsErr.message}`);
      });
    }
    return enabled;
  }

  /**
   * 接收请求可操作通知（Ask 档后台态）：正文点击回链 S06；接受/拒绝动作钮
   * WantAgent 携 decision+fingerprint+sessionId 拉起 EntryAbility 完成决策
   * （onNewWant→AppHost 挂起决策 resolve）。固定 id 重复 publish 原地更新。
   */
  publishIncomingRequest(request: IncomingRequest, sessionId: string): void {
    const title: string = localeString(this.context, $r('app.string.notify_request_title'));
    const text: string = localeStringFormat(this.context, $r('app.string.notify_request_text'),
      request.sender.alias, request.files.length);
    const acceptTitle: string = localeString(this.context, $r('app.string.notify_accept'));
    const rejectTitle: string = localeString(this.context, $r('app.string.notify_reject'));
    const fingerprint: string = request.sender.fingerprint;
    this.run(async (): Promise<void> => {
      const body: WantAgent = await this.makeAgent(this.routeParams('receive', sessionId), 3);
      const acceptParams: Record<string, Object> = this.routeParams('receive', sessionId);
      acceptParams['decision'] = 'accept';
      acceptParams['fingerprint'] = fingerprint;
      const rejectParams: Record<string, Object> = this.routeParams('receive', sessionId);
      rejectParams['decision'] = 'reject';
      rejectParams['fingerprint'] = fingerprint;
      const accept: WantAgent = await this.makeAgent(acceptParams, 4);
      const reject: WantAgent = await this.makeAgent(rejectParams, 5);
      const normal: notificationManager.NotificationBasicContent = { title: title, text: text };
      const content: notificationManager.NotificationContent = {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: normal
      };
      const actions: notificationManager.NotificationActionButton[] = [
        { title: acceptTitle, wantAgent: accept },
        { title: rejectTitle, wantAgent: reject }
      ];
      const publishRequest: notificationManager.NotificationRequest = {
        id: NOTIFY_ID_INCOMING,
        content: content,
        wantAgent: body,
        actionButtons: actions
      };
      await notificationManager.publish(publishRequest);
      this.log(`接收请求通知已发 id=${NOTIFY_ID_INCOMING} session=${sessionId}`);
    });
  }

  /**
   * 传输结果通知（三场景之二，后台态终态）：kind 三终态映射标题，summary 由
   * 装配侧取串组装；wantParams 携回链路由（点击定位 S02 历史）。
   */
  publishTransferResult(kind: 'completed' | 'failed' | 'cancelled', summary: string,
    wantParams: Record<string, string>): void {
    const titleRes: Resource = kind === 'completed' ? $r('app.string.notify_result_completed') :
      (kind === 'failed' ? $r('app.string.notify_result_failed') : $r('app.string.notify_result_cancelled'));
    const title: string = localeString(this.context, titleRes);
    this.run(async (): Promise<void> => {
      const params: Record<string, Object> = {};
      for (const key of Object.keys(wantParams)) {
        params[key] = wantParams[key];
      }
      const agent: WantAgent = await this.makeAgent(params, 2);
      const normal: notificationManager.NotificationBasicContent = { title: title, text: summary };
      const content: notificationManager.NotificationContent = {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: normal
      };
      const publishRequest: notificationManager.NotificationRequest = {
        id: NOTIFY_ID_RESULT,
        content: content,
        wantAgent: agent
      };
      await notificationManager.publish(publishRequest);
      this.log(`传输结果通知已发 id=${NOTIFY_ID_RESULT} kind=${kind}`);
    });
  }

  /**
   * 常驻「AirLane 运行中」（在线态摘要+最近传输摘要+点按拉起；不可划除，固定 id
   * 原地更新）。recentSummary 默认参（''=无最近传输仅在线数——既有单参调用点
   * 零改动保锚）；非空时追加最近传输摘要行（上位稿 §8.11 常驻通知完整形态）。
   */
  publishPersistent(onlineCount: number, recentSummary: string = ''): void {
    const title: string = localeString(this.context, $r('app.string.menu_running_title'));
    const onlineText: string = localeStringFormat(this.context, $r('app.string.menu_running_text'), onlineCount);
    const text: string = recentSummary !== '' ? `${onlineText}\n${recentSummary}` : onlineText;
    this.run(async (): Promise<void> => {
      const agent: WantAgent = await this.makeAgent({}, 1);
      const normal: notificationManager.NotificationBasicContent = { title: title, text: text };
      const content: notificationManager.NotificationContent = {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: normal
      };
      const publishRequest: notificationManager.NotificationRequest = {
        id: NOTIFY_ID_PERSISTENT,
        content: content,
        isOngoing: true,
        isUnremovable: true,
        wantAgent: agent
      };
      await notificationManager.publish(publishRequest);
    });
  }

  /** 常驻通知撤销（引擎收尾）。 */
  cancelPersistent(): void {
    this.run(async (): Promise<void> => {
      await notificationManager.cancel(NOTIFY_ID_PERSISTENT);
    });
  }

  /** 接收请求通知撤销（决策落定后收尾）。 */
  cancelIncomingRequest(): void {
    this.run(async (): Promise<void> => {
      await notificationManager.cancel(NOTIFY_ID_INCOMING);
    });
  }

  private routeParams(route: string, sessionId: string): Record<string, Object> {
    const params: Record<string, Object> = {};
    params[WANT_ROUTE_KEY] = route;
    params['sessionId'] = sessionId;
    return params;
  }

  /**
   * WantAgent 构造：requestCode 按场景/动作区分（同码 UPDATE_PRESENT_FLAG
   * 原地更新 extras——同场景最新参数生效，跨场景互不覆盖）。
   */
  private async makeAgent(parameters: Record<string, Object>, requestCode: number): Promise<WantAgent> {
    const want: Want = {
      bundleName: this.context.abilityInfo.bundleName,
      abilityName: ENTRY_ABILITY,
      parameters: parameters
    };
    const info: wantAgent.WantAgentInfo = {
      wants: [want],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: requestCode,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    return wantAgent.getWantAgent(info);
  }

  /** 发布执行器：fire-and-forget，异常入日志不炸调用路径。 */
  private run(operation: () => Promise<void>): void {
    operation().catch((err: BusinessError): void => {
      this.log(`通知操作失败: ${err.message}`);
    });
  }
}
