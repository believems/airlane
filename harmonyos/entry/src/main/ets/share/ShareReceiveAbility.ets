/**
 * 系统分享接收侧（ShareExtensionAbility，extends UIExtensionAbility）：
 * 分享会话经 onSessionCreate(want, session) 送达。解析双通道：
 * - 主通道 systemShare.getSharedData(want)（ShareKit 官方解包，分享面板
 *   标准投递形态）→ SharedRecord.content/uri 归一；
 * - 兜底通道 want.parameters 直解（经典 sendData 隐式 Want 形态，
 *   ability.params.stream uri 列表 + ability.params.text 文本）。
 * 载荷判定纯函数见 share/SharePayload（单测直测）。非空载荷经主应用回链
 * 转入发送选择流：startAbility EntryAbility 携 compose 路由+ShareHandoff
 * 载荷+FLAG_AUTH_READ_URI_PERMISSION 授读转发（URI 权限转发链真机实证，
 * 失败降级=载荷先拷沙箱中转预案真机裁）；面板内加载落地页呈现载荷摘要。
 */
import ShareExtensionAbility from '@ohos.app.ability.ShareExtensionAbility';
import { UIExtensionContentSession, Want, wantConstant, ConfigurationConstant } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { shareClassify, shareExtractFromWant, shareHandoffEligible, SharePayload } from './SharePayload';
import { WANT_ROUTE_KEY, AIRLANE_SHARE_TEXT, AIRLANE_SHARE_URIS } from '../ui/viewmodel/NavParams';

const LOG_DOMAIN = 0x0000;
const LOG_TAG = 'AirLane';
const SHARE_LANDING_PAGE = 'share/ShareLandingPage';
const MAIN_ABILITY_NAME = 'EntryAbility';

export default class ShareReceiveAbility extends ShareExtensionAbility {
  onSessionCreate(want: Want, session: UIExtensionContentSession): void {
    this.resolvePayload(want).then((payload: SharePayload): void => {
      this.handoffToMainApp(payload);
      this.loadLanding(session, payload);
    }).catch((err: Error): void => {
      hilog.error(LOG_DOMAIN, LOG_TAG, '分享会话处理异常: %{public}s', err.message);
      this.loadLanding(session, shareClassify('', []));
    });
  }

  onSessionDestroy(session: UIExtensionContentSession): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, '%{public}s', '分享会话结束');
  }

  /**
   * 主通道 ShareKit 官方解包；不可用（非面板投递/syscap 缺失）时
   * 兜底 want.parameters 直解。异常按统一口径重抛 Error。
   */
  private async resolvePayload(want: Want): Promise<SharePayload> {
    try {
      const data: systemShare.SharedData = await systemShare.getSharedData(want);
      const records: systemShare.SharedRecord[] = data.getRecords();
      let text: string = '';
      const uris: string[] = [];
      for (const record of records) {
        const recordUri: string = record.uri === undefined ? '' : record.uri;
        const recordContent: string = record.content === undefined ? '' : record.content;
        if (recordUri.length > 0) {
          uris.push(recordUri);
        } else if (recordContent.length > 0) {
          text = text.length > 0 ? `${text}\n${recordContent}` : recordContent;
        }
      }
      return shareClassify(text, uris);
    } catch (err) {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'getSharedData 不可用（%{public}s），回退 want.parameters 直解',
        (err as Error).message);
      const parameters: Record<string, Object> | undefined = want.parameters;
      const uri: string = want.uri === undefined ? '' : want.uri;
      const type: string = want.type === undefined ? '' : want.type;
      return shareExtractFromWant(parameters, uri, type);
    }
  }

  /**
   * 主应用回链（S04 发送选择流预置）：compose 路由+载荷键与 NavParams
   * 消费侧同源常量；授读标志转发 URI 读权限（跨 Ability 重授链真机实证，
   * 失败降级=载荷先拷沙箱中转预案真机裁——失败如实打点不静默）。
   * 空载荷不进回链（shareHandoffEligible 门槛）。
   */
  private handoffToMainApp(payload: SharePayload): void {
    if (!shareHandoffEligible(payload)) {
      return;
    }
    const parameters: Record<string, Object> = {};
    parameters[WANT_ROUTE_KEY] = 'compose';
    parameters[AIRLANE_SHARE_TEXT] = payload.text;
    parameters[AIRLANE_SHARE_URIS] = payload.uris;
    const want: Want = {
      bundleName: this.context.applicationInfo.name,
      abilityName: MAIN_ABILITY_NAME,
      parameters: parameters,
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
    };
    this.context.startAbility(want).catch((err: Error): void => {
      hilog.error(LOG_DOMAIN, LOG_TAG, '分享回链主应用失败（沙箱中转降级预案真机裁）: %{public}s', err.message);
    });
  }

  /**
   * 分享落地页：payload 摘要经 LocalStorage 注入（kind/text/uriCount/
   * uriList/mode 五键），面板内呈现（A 稿 S15）。mode 取本进程 config.colorMode
   * （share 侧无 AppHost 装配面）；手动档同进程传导行为官方未承诺，挂真机实测。
   */
  private loadLanding(session: UIExtensionContentSession, payload: SharePayload): void {
    const storage: LocalStorage = new LocalStorage();
    storage.setOrCreate('kind', payload.kind as string);
    storage.setOrCreate('text', payload.text);
    storage.setOrCreate('uriCount', payload.uris.length);
    storage.setOrCreate('uriList', payload.uris.join('\n'));
    storage.setOrCreate('mode',
      this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ? 'dark' : 'light');
    session.loadContent(SHARE_LANDING_PAGE, storage);
  }
}