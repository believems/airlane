/**
 * 停机坪网关（netstack）：DocumentViewPicker.save DOWNLOAD 模式
 * （API 12 起）免弹窗静默取 `Download/<包名>/` 目录 URI——返回 URI 已具备
 * 持久化权限，FileUri→真实路径后 fileIo 直操作不再依赖前台。存档 URI 直用
 * （无 picker 往返），取消/失败如实返 ok=false（沙箱兜底由引擎编排面承载）。
 * 设备壳（DocumentViewPicker/fileIo kit）host 不测，编排流 host 钉死。
 * 接位删除 DownloadDirGateway（pick/activate/persistPermission 全链退役——
 * DOWNLOAD 模式 URI 原生持久化，persistPermission 全仓零调用点）。
 */
import { common } from '@kit.AbilityKit';
import { picker, fileUri, fileIo as fs } from '@kit.CoreFileKit';

/** 公共目录确保结果（ok=目录 URI 就绪携真实路径；取消/失败/件缺 ok=false 空串）。 */
export interface PublicDirOutcome {
  ok: boolean;
  uri: string;
  path: string;
}

/** 停机坪设备接口（引擎 EngineParts.publicDir 件面消费，可选+可 null 双兜底）。 */
export interface PublicDirFace {
  /**
   * 公共目录确保：存档 URI 非空直用（零 picker 往返，后台可调）；空则前台
   * save(DOWNLOAD) 静默取目录 URI（picker 须界面 UIAbility 前台调用，后台
   * 调用失败如实 ok=false）。取消/失败 ok=false。
   */
  ensureDir(archivedUri: string): Promise<PublicDirOutcome>;
  /**
   * 目录可写性探针：以探针文件 openSync(CREATE)→write→close→unlink 实证可写，
   * 用毕即清不留残件；任一环节失败=不可写（引擎回退沙箱兜底）。**不 mkdir**
   * （DOWNLOAD 模式目录由系统创建，探针只实证现势可写）。
   */
  probeWritable(path: string): Promise<boolean>;
  /** 存档 URI→真实路径解析薄壳（fileUri.FileUri(uri).path）。 */
  resolvePath(uri: string): string;
  /** 目录项清单（容错：目录缺失/不可读返回空数组）。 */
  listNames(dir: string): string[];
  /**
   * 迁移执行算子（copyFile+unlink）：copyFileSync(sandbox→public) 成功后
   * unlinkSync 沙箱源；copy 失败=false（源留沙箱下轮重试）；copy 成功 unlink
   * 失败=false（公共已落副本、源残留——下轮按公共名单冲突改名重拷的重复面
   * 由调用方如实打点，沙箱残件无用户可见面）。
   */
  copyThenUnlink(sourcePath: string, targetPath: string): boolean;
  /** 文件删除（迁移/清理面）。 */
  unlinkFile(path: string): boolean;
}

export class PublicDownloadGateway implements PublicDirFace {
  private context: common.UIAbilityContext;
  private log: (line: string) => void;

  constructor(context: common.UIAbilityContext, log: (line: string) => void) {
    this.context = context;
    this.log = log;
  }

  async ensureDir(archivedUri: string): Promise<PublicDirOutcome> {
    if (archivedUri !== '') {
      try {
        const path: string = this.resolvePath(archivedUri);
        const outcome: PublicDirOutcome = { ok: true, uri: archivedUri, path: path };
        return outcome;
      } catch (err) {
        this.log(`存档 URI 解析失败（${(err as Error).message}），走重取`);
      }
    }
    try {
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(this.context);
      const options: picker.DocumentSaveOptions = {
        newFileNames: ['airlane-ignore.txt'],
        pickerMode: picker.DocumentPickerMode.DOWNLOAD
      };
      const uris: string[] = await documentPicker.save(options);
      if (uris.length === 0) {
        this.log('DOWNLOAD 模式保存取消');
        const cancelled: PublicDirOutcome = { ok: false, uri: '', path: '' };
        return cancelled;
      }
      const uri: string = uris[0];
      const path: string = this.resolvePath(uri);
      this.log(`停机坪目录已就绪 ${uri}`);
      const outcome: PublicDirOutcome = { ok: true, uri: uri, path: path };
      return outcome;
    } catch (err) {
      this.log(`DOWNLOAD 模式保存失败: ${(err as Error).message}`);
      const failed: PublicDirOutcome = { ok: false, uri: '', path: '' };
      return failed;
    }
  }

  async probeWritable(path: string): Promise<boolean> {
    const probe: string = `${path}/__airlane_wprobe__.tmp`;
    let fd: number = -1;
    try {
      const file: fs.File = fs.openSync(probe,
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fd = file.fd;
      fs.writeSync(fd, new ArrayBuffer(1));
      fs.closeSync(fd);
      fd = -1;
      fs.unlinkSync(probe);
      return true;
    } catch (err) {
      this.log(`停机坪可写性探针失败（${(err as Error).message}），回退沙箱兜底`);
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (closeErr) {
          // 句柄关闭失败继续清残件
        }
      }
      try {
        if (fs.accessSync(probe)) {
          fs.unlinkSync(probe);
        }
      } catch (cleanErr) {
        // 残件清理尽力而为
      }
      return false;
    }
  }

  resolvePath(uri: string): string {
    return new fileUri.FileUri(uri).path;
  }

  listNames(dir: string): string[] {
    try {
      return fs.listFileSync(dir);
    } catch (err) {
      this.log(`目录清单读取失败（${(err as Error).message}）：${dir}`);
      return [];
    }
  }

  copyThenUnlink(sourcePath: string, targetPath: string): boolean {
    try {
      fs.copyFileSync(sourcePath, targetPath);
    } catch (err) {
      this.log(`迁移拷贝失败（${(err as Error).message}）：${sourcePath}`);
      return false;
    }
    try {
      fs.unlinkSync(sourcePath);
    } catch (err) {
      this.log(`迁移删源失败（${(err as Error).message}）：${sourcePath}`);
      return false;
    }
    return true;
  }

  unlinkFile(path: string): boolean {
    try {
      fs.unlinkSync(path);
      return true;
    } catch (err) {
      this.log(`文件删除失败（${(err as Error).message}）：${path}`);
      return false;
    }
  }
}
