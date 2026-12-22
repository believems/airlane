/**
 * 授权目录网关（netstack，D5 甲）：DocumentViewPicker 文件夹选取→URI+
 * persistPermission 持久授权；activate=activatePermission 重激活（重启后
 * 持久授权失效语义——A 稿 §10「重启后需激活·点按重新授权」）。激活失败
 * 保持沙箱兜底由引擎编排面承载，本件如实返回选取/授权结果。
 * 设备壳（DocumentViewPicker/fileshare kit）host 不测，编排流 host 钉死。
 */
import { common } from '@kit.AbilityKit';
import { picker, fileShare } from '@kit.CoreFileKit';

/** 授权目录设备接口（引擎 EngineParts.downloadDir 件面消费）。 */
export interface DownloadDirFace {
  pick(): Promise<string | null>;
  activate(uri: string): Promise<boolean>;
}

export class DownloadDirGateway implements DownloadDirFace {
  private context: common.UIAbilityContext;
  private log: (line: string) => void;

  constructor(context: common.UIAbilityContext, log: (line: string) => void) {
    this.context = context;
    this.log = log;
  }

  /**
   * 目录选取：DocumentViewPicker select(FOLDER)→URI；选取即持久授权
   * （persistPermission 读写模式——重启后重激活的数据源）；取消/失败 null。
   */
  async pick(): Promise<string | null> {
    try {
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(this.context);
      const options: picker.DocumentSelectOptions = { selectMode: picker.DocumentSelectMode.FOLDER };
      const uris: string[] = await documentPicker.select(options);
      if (uris.length === 0) {
        this.log('目录选取取消');
        return null;
      }
      const uri: string = uris[0];
      const policy: fileShare.PolicyInfo = {
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
      };
      await fileShare.persistPermission([policy]);
      this.log(`目录已选取并持久授权 ${uri}`);
      return uri;
    } catch (err) {
      this.log(`目录选取失败: ${(err as Error).message}`);
      return null;
    }
  }

  /**
   * 重激活：activatePermission 启用已持久授权的 URI（重启后失效语义——
   * 成功 true/失败 false 如实返回，沙箱兜底由引擎编排）。
   */
  async activate(uri: string): Promise<boolean> {
    try {
      const policy: fileShare.PolicyInfo = {
        uri: uri,
        operationMode: fileShare.OperationMode.READ_MODE | fileShare.OperationMode.WRITE_MODE
      };
      await fileShare.activatePermission([policy]);
      this.log(`目录授权已重激活 ${uri}`);
      return true;
    } catch (err) {
      this.log(`目录授权重激活失败（${(err as Error).message}），保持沙箱兜底`);
      return false;
    }
  }
}