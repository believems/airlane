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
    fs.renameSync(from, to);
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