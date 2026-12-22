/**
 * 系统分享发起侧网关（netstack，PocShareSender 转正）：隐式 Want
 * ohos.want.action.sendData 调系统分享面板——文本走 text/plain +
 * ability.params.text；文件走真实 URI 入参 + ability.params.stream uri
 * 列表 + FLAG_AUTH_READ_URI_PERMISSION 授读。面板实际呈现/富类型差异
 * 真机实证校准。设备壳（want 投递）host 不测。
 */
import { common, Want, wantConstant } from '@kit.AbilityKit';
import { SHARE_KEY_STREAM, SHARE_KEY_TEXT, SHARE_MIME_TEXT } from '../share/SharePayload';

const ACTION_SEND_DATA = 'ohos.want.action.sendData';

export class ShareOutGateway {
  private context: common.UIAbilityContext;
  private log: (line: string) => void;

  constructor(context: common.UIAbilityContext, log: (line: string) => void) {
    this.context = context;
    this.log = log;
  }

  /** 分享文本：text/plain + ability.params.text 承载内容。 */
  async shareText(text: string): Promise<void> {
    const parameters: Record<string, Object> = {};
    parameters[SHARE_KEY_TEXT] = text;
    const want: Want = {
      action: ACTION_SEND_DATA,
      type: SHARE_MIME_TEXT,
      parameters: parameters
    };
    await this.context.startAbility(want);
    this.log(`分享文本已发 ${text.length} 字符（隐式 Want sendData）`);
  }

  /** 分享文件：真实 URI 入参 + stream 列表 + 授读标志（首 URI 承载 want.uri）。 */
  async shareFiles(uris: string[], type: string): Promise<void> {
    const parameters: Record<string, Object> = {};
    parameters[SHARE_KEY_STREAM] = uris;
    const want: Want = {
      action: ACTION_SEND_DATA,
      uri: uris.length > 0 ? uris[0] : '',
      type: type,
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION,
      parameters: parameters
    };
    await this.context.startAbility(want);
    this.log(`分享文件已发 ${uris.length} 条（授读 FLAG_AUTH_READ_URI_PERMISSION）`);
  }
}