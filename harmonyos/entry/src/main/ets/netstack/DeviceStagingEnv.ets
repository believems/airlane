/**
 * staging 设备侧环境承载（netstack 薄壳）：StagingFs 以 fileIo 实现
 * （句柄式写/fsync/改名），StagingDigest 以 cryptoFramework createMd('SHA256')
 * 实现增量摘要。设备 API 运行验收挂真机，host 侧只保编译。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { StagingDigest, StagingEnv, StagingFs } from '../core/transfer/Staging';

class FileIoStagingFs implements StagingFs {
  exists(path: string): boolean {
    return fs.accessSync(path);
  }

  mkdir(path: string): void {
    fs.mkdirSync(path, true);
  }

  listNames(dir: string): string[] {
    return fs.listFileSync(dir);
  }

  openWrite(path: string): number {
    const file: fs.File = fs.openSync(path,
      fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    return file.fd;
  }

  write(handle: number, data: ArrayBuffer): void {
    fs.writeSync(handle, data);
  }

  sync(handle: number): void {
    fs.fsyncSync(handle);
  }

  close(handle: number): void {
    fs.closeSync(handle);
  }

  rename(from: string, to: string): void {
    // 公共下载目录（停机坪）rename 拒绝窗消解（模拟器实证：save(DOWNLOAD) 于
    // 当前进程内重取目录后的窗口期 renameSync 被拒，稳态 rename 恒过）：save(DOWNLOAD)
    // 于当前进程内（重）取目录后的窗口期 renameSync 被拒 Permission denied
    // （稳态 rename 恒过），copyFileSync+unlinkSync 全程可用——fast path
    // renameSync 稳态零变化，拒绝窗内回退 copy+unlink 全功能等价落盘。
    try {
      fs.renameSync(from, to);
      return;
    } catch (err) {
      // rename 被拒走 copy+unlink 回退
    }
    try {
      fs.copyFileSync(from, to);
    } catch (copyErr) {
      throw new Error(`staging rename 回退拷贝失败: ${(copyErr as Error).message}`);
    }
    try {
      fs.unlinkSync(from);
    } catch (unlinkErr) {
      // 删源失败不阻断（.part 残件留置，终态已落公共目录）
    }
  }

  unlink(path: string): void {
    fs.unlinkSync(path);
  }
}

class CryptoStagingDigest implements StagingDigest {
  private md: cryptoFramework.Md = cryptoFramework.createMd('SHA256');

  async update(data: Uint8Array): Promise<void> {
    const input: cryptoFramework.DataBlob = { data: data };
    await this.md.update(input);
  }

  async digest(): Promise<Uint8Array> {
    const out: cryptoFramework.DataBlob = await this.md.digest();
    return out.data;
  }
}

export class DeviceStagingEnv implements StagingEnv {
  fs: StagingFs = new FileIoStagingFs();

  createDigest(): StagingDigest {
    return new CryptoStagingDigest();
  }
}