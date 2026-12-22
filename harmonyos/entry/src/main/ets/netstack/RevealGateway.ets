/**
 * 揭示等价网关（netstack，D6 预案三通道）：历史源路径→系统跳转揭示。
 * image/video→相册定位 want（photoAccessHelper 相册 URI 形态——预案形态，
 * 真机实证后校准）；其余→隐式 Want viewData+fileUri 打开文件；两通道
 * 失败→文件管理器 want 兜底；全失败→'unavailable'。各通道失败降级链
 * 如实打点（跳转形态未实证，预案实现+真机挂起）。
 * 设备壳（want 跳转）host 不测，dispatch 流经引擎 fake 件钉死。
 */
import { common, Want, wantConstant } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';

/** 揭示结果三值：opened 直接打开/fellBackToManager 文件管理器兜底/unavailable 全失败。 */
export type RevealOutcome = 'opened' | 'fellBackToManager' | 'unavailable';

/** 揭示目标（path=历史 sourcePath 或 saved finalPath；fileType=历史 fileType）。 */
export interface RevealTarget {
  path: string;
  fileType: string;
}

/** 揭示设备接口（引擎 EngineParts.reveal 件面消费）。 */
export interface RevealFace {
  reveal(target: RevealTarget): Promise<RevealOutcome>;
}

const ACTION_VIEW_DATA = 'ohos.want.action.viewData';
// 文件管理器兜底通道（预案形态——真机实证后校准）
const FILE_MANAGER_BUNDLE = 'com.huawei.hmos.files';
const MEDIA_URI_PREFIX = 'file://media/';

export class RevealGateway implements RevealFace {
  private context: common.UIAbilityContext;
  private log: (line: string) => void;

  constructor(context: common.UIAbilityContext, log: (line: string) => void) {
    this.context = context;
    this.log = log;
  }

  async reveal(target: RevealTarget): Promise<RevealOutcome> {
    if (target.path === '') {
      return 'unavailable';
    }
    const fileUriValue: string = target.path.startsWith('file://') ?
      target.path : fileUri.getUriFromPath(target.path);
    const type: string = target.fileType !== '' ? target.fileType : '*/*';
    const isMedia: boolean = type.startsWith('image/') || type.startsWith('video/');
    if (isMedia) {
      // 通道一：相册定位（媒体库 URI 原样承载；沙箱路径以 fileUri 形态预案跳转）
      const albumUri: string = target.path.startsWith(MEDIA_URI_PREFIX) ? target.path : fileUriValue;
      try {
        const want: Want = {
          action: ACTION_VIEW_DATA,
          uri: albumUri,
          type: type,
          flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
        };
        await this.context.startAbility(want);
        this.log(`揭示相册定位通道打开 type=${type}`);
        return 'opened';
      } catch (err) {
        this.log(`揭示相册定位通道失败（${(err as Error).message}），降级打开文件通道`);
      }
    }
    // 通道二：打开文件（隐式 Want viewData+fileUri）
    try {
      const want: Want = {
        action: ACTION_VIEW_DATA,
        uri: fileUriValue,
        type: type,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
      };
      await this.context.startAbility(want);
      this.log(`揭示打开文件通道打开 type=${type}`);
      return 'opened';
    } catch (err) {
      this.log(`揭示打开文件通道失败（${(err as Error).message}），降级文件管理器兜底`);
    }
    // 通道三：文件管理器兜底
    try {
      const want: Want = {
        bundleName: FILE_MANAGER_BUNDLE,
        uri: fileUriValue,
        type: type,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
      };
      await this.context.startAbility(want);
      this.log('揭示文件管理器兜底打开');
      return 'fellBackToManager';
    } catch (err) {
      this.log(`揭示文件管理器兜底失败（${(err as Error).message}），全通道不可用`);
    }
    return 'unavailable';
  }
}