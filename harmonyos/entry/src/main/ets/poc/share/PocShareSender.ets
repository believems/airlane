import { common, Want, wantConstant } from '@kit.AbilityKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { PocLog } from '../PocLog';
import { POC_SHARE_KEY_STREAM, POC_SHARE_KEY_TEXT, POC_SHARE_MIME_TEXT } from './PocShareReceiver';

/**
 * 系统分享发起侧：隐式 Want 调系统分享面板。
 * Want{action:'ohos.want.action.sendData', type, uri, parameters} 经
 * context.startAbility 投递——文本走 text/plain + ability.params.text；
 * 文件走 cacheDir 演示件 fileUri + ability.params.stream uri 列表 +
 * FLAG_AUTH_READ_URI_PERMISSION 授读。面板实际呈现/富类型差异真机实测后置。
 * 对照：ShareKit systemShare.ShareController.show 为官方面板触发器，
 * 本 PoC 按任务口径取隐式 Want 通道，两者呈现差异实测后置。
 */
export const POC_SHARE_ACTION_SEND_DATA = 'ohos.want.action.sendData';
const POC_SHARE_DEMO_FILE_BODY = 'AirLane PoC share file payload';

export class PocShareSender {
  private context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  /**
   * 分享文本：text/plain + ability.params.text 承载内容。
   */
  async shareText(text: string): Promise<void> {
    const parameters: Record<string, Object> = {};
    parameters[POC_SHARE_KEY_TEXT] = text;
    const want: Want = {
      action: POC_SHARE_ACTION_SEND_DATA,
      type: POC_SHARE_MIME_TEXT,
      parameters: parameters
    };
    await this.context.startAbility(want);
    PocLog.append('share-tx', `分享文本已发 ${text.length} 字符（隐式 Want sendData）`);
  }

  /**
   * 分享文件：cacheDir 落演示件 → fileUri.getUriFromPath →
   * sendData + uri + stream 列表 + 授读标志。
   */
  async shareDemoFile(): Promise<void> {
    const dir: string = `${this.context.cacheDir}/poc-share`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
    }
    const name: string = `poc-share-${Date.now()}.txt`;
    const path: string = `${dir}/${name}`;
    const file: fs.File = fs.openSync(path,
      fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, POC_SHARE_DEMO_FILE_BODY);
    fs.closeSync(file);
    const uri: string = fileUri.getUriFromPath(path);
    const uris: string[] = [uri];
    const parameters: Record<string, Object> = {};
    parameters[POC_SHARE_KEY_STREAM] = uris;
    const want: Want = {
      action: POC_SHARE_ACTION_SEND_DATA,
      uri: uri,
      type: POC_SHARE_MIME_TEXT,
      flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION,
      parameters: parameters
    };
    await this.context.startAbility(want);
    PocLog.append('share-tx', `分享文件已发 ${name} uri=${uri}（授读 FLAG_AUTH_READ_URI_PERMISSION）`);
  }
}
