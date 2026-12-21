import ShareExtensionAbility from '@ohos.app.ability.ShareExtensionAbility';
import { UIExtensionContentSession, Want } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { PocLog } from '../PocLog';
import { pocShareClassify, pocShareExtractFromWant, PocSharePayload } from './PocShareRules';

export { pocShareClassify, pocShareExtractFromWant, PocSharePayload, PocSharePayloadKind,
  POC_SHARE_KEY_STREAM, POC_SHARE_KEY_TEXT, POC_SHARE_MIME_TEXT } from './PocShareRules';

/**
 * 系统分享接收侧（ShareExtensionAbility，extends UIExtensionAbility）。
 * 分享回调实核：ShareExtensionAbility d.ts 本体为空壳，生命周期承自
 * UIExtensionAbility——分享会话经 onSessionCreate(want, session) 送达。
 * 解析双通道：
 * - 主通道 systemShare.getSharedData(want)（ShareKit 官方解包，HarmonyOS
 *   NEXT 分享面板标准投递形态）→ SharedRecord.content/uri 归一；
 * - 兜底通道 want.parameters 直解（经典 sendData 隐式 Want 形态，
 *   ability.params.stream uri 列表 + ability.params.text 文本）。
 * 三载荷分流纯函数见 PocShareRules（单测直测）：纯文本 / 单文件 uri / 多文件 uri。
 * 命中后转入「发送选择流」PoC 占位：打点 + 存进程内待发送列表 +
 * 加载分享落地页。面板实际呈现/富类型差异真机实测后置。
 */
const POC_SHARE_LANDING_PAGE = 'poc/share/PocShareLanding';

export default class PocShareReceiver extends ShareExtensionAbility {
  /** 进程内待发送列表（「发送选择流」PoC 占位，自检台可查数）。 */
  private static pending: PocSharePayload[] = [];

  static pendingCount(): number {
    return PocShareReceiver.pending.length;
  }

  static pendingSnapshot(): PocSharePayload[] {
    return PocShareReceiver.pending.slice();
  }

  static clearPending(): void {
    PocShareReceiver.pending = [];
    PocLog.append('share-rx', '待发送列表已清空');
  }

  onSessionCreate(want: Want, session: UIExtensionContentSession): void {
    const action: string = want.action === undefined ? '' : want.action;
    const uri: string = want.uri === undefined ? '' : want.uri;
    const type: string = want.type === undefined ? '' : want.type;
    PocLog.append('share-rx', `onSessionCreate action=${action} uri=${uri} type=${type}`);
    this.logWantParamKeys(want);
    this.resolvePayload(want).then((payload: PocSharePayload): void => {
      PocShareReceiver.pending.push(payload);
      PocLog.append('share-rx',
        `载荷形态=${payload.kind} 文本${payload.text.length}字符 uri${payload.uris.length}条 · ` +
        `待发送队列=${PocShareReceiver.pending.length}（发送选择流 PoC 占位）`);
      this.loadLanding(session, payload);
    }).catch((err: Error): void => {
      PocLog.append('share-rx', `会话处理异常: ${(err as Error).message}`);
      this.loadLanding(session, pocShareClassify('', []));
    });
  }

  onSessionDestroy(session: UIExtensionContentSession): void {
    PocLog.append('share-rx', 'onSessionDestroy 分享会话结束');
  }

  /**
   * 主通道 ShareKit 官方解包；不可用（非面板投递/syscap 缺失）时
   * 兜底 want.parameters 直解。异常按统一口径重抛 Error。
   */
  private async resolvePayload(want: Want): Promise<PocSharePayload> {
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
      PocLog.append('share-rx', `ShareKit getSharedData records=${records.length}`);
      return pocShareClassify(text, uris);
    } catch (err) {
      PocLog.append('share-rx', `getSharedData 不可用（${(err as Error).message}），回退 want.parameters 直解`);
      const parameters: Record<string, Object> | undefined = want.parameters;
      const uri: string = want.uri === undefined ? '' : want.uri;
      const type: string = want.type === undefined ? '' : want.type;
      return pocShareExtractFromWant(parameters, uri, type);
    }
  }

  private logWantParamKeys(want: Want): void {
    const parameters: Record<string, Object> | undefined = want.parameters;
    if (parameters === undefined) {
      PocLog.append('share-rx', 'want.parameters 为空');
      return;
    }
    const keys: string[] = Object.keys(parameters);
    PocLog.append('share-rx', `want.parameters keys=[${keys.join(',')}]（真机键名实测后置）`);
  }

  /**
   * 分享落地页：payload 摘要经 LocalStorage 注入（ kind / text /
   * uriCount / uriList 四键）。面板内呈现形态真机实测后置。
   */
  private loadLanding(session: UIExtensionContentSession, payload: PocSharePayload): void {
    const storage: LocalStorage = new LocalStorage();
    storage.setOrCreate('kind', payload.kind as string);
    storage.setOrCreate('text', payload.text);
    storage.setOrCreate('uriCount', payload.uris.length);
    storage.setOrCreate('uriList', payload.uris.join('\n'));
    session.loadContent(POC_SHARE_LANDING_PAGE, storage);
  }
}
