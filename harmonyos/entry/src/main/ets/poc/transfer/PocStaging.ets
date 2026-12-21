import { fileIo as fs } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { PocLog } from '../PocLog';
import { pocBytesToHex } from '../tls/PocFingerprint';

export const POC_STAGING_PART_SUFFIX = '.part';
const POC_STAGING_MAX_COLLISION_PROBES = 10000;

export interface PocStagingResult {
  finalPath: string;
  renamed: boolean;
  sha256Hex: string;
  sha256Matched: boolean;
}

function pocJoinPath(dir: string, name: string): string {
  const separator: string = dir.endsWith('/') ? '' : '/';
  return `${dir}${separator}${name}`;
}

/**
 * 同名冲突循环探测（纯函数，单测直测）：
 * 「stem (N).ext」自 N=1 递增，取首个不存在于 existingNames 的名字；
 * 无扩展名（含点前缀隐藏文件）整名作 stem；超探测上限抛错。
 */
export function makeConflictFreeName(existingNames: Set<string>, fileName: string): string {
  if (!existingNames.has(fileName)) {
    return fileName;
  }
  const dotIndex: number = fileName.lastIndexOf('.');
  const stem: string = dotIndex > 0 ? fileName.substring(0, dotIndex) : fileName;
  const extWithDot: string = dotIndex > 0 ? fileName.substring(dotIndex) : '';
  for (let n = 1; n <= POC_STAGING_MAX_COLLISION_PROBES; n++) {
    const candidate: string = `${stem} (${n})${extWithDot}`;
    if (!existingNames.has(candidate)) {
      return candidate;
    }
  }
  throw new Error(`冲突重命名探测超限（>${POC_STAGING_MAX_COLLISION_PROBES}）: ${fileName}`);
}

/**
 * staging 落盘引擎：openStaging → writeChunk×N → finish（可带期望 sha256）。
 * 链路：.part 流式写（fd 复用 writeSync + sha256 增量累积）→ fsync →
 * 摘要比对（不符=标记，不删文件）→ 冲突探测 → 原子改名去 .part；
 * 失败路径清理 .part 残件（abort 与 finish 内部异常均清理）。
 * 一次 openStaging 对应一次 finish/abort，终态后实例不可复用。
 */
export class PocStaging {
  private fd: number = -1;
  private md: cryptoFramework.Md | null = null;
  private dir: string = '';
  private fileName: string = '';
  private partPath: string = '';
  private opened: boolean = false;

  async openStaging(dir: string, fileName: string): Promise<void> {
    if (this.opened) {
      throw new Error('staging 已打开，不可重复 open');
    }
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir, true);
      PocLog.append('staging', `mkdir ${dir}`);
    }
    this.dir = dir;
    this.fileName = fileName;
    this.partPath = pocJoinPath(dir, `${fileName}${POC_STAGING_PART_SUFFIX}`);
    const file: fs.File = fs.openSync(this.partPath,
      fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    this.fd = file.fd;
    this.md = cryptoFramework.createMd('SHA256');
    this.opened = true;
    PocLog.append('staging', `open ${this.partPath}`);
  }

  async writeChunk(chunk: Uint8Array): Promise<void> {
    this.requireOpen('writeChunk');
    // 独立拷贝规避 Uint8Array 视图（byteOffset/共享 buffer）直接落盘的越界写
    const buffer: ArrayBuffer = new ArrayBuffer(chunk.byteLength);
    const view: Uint8Array = new Uint8Array(buffer);
    view.set(chunk);
    fs.writeSync(this.fd, buffer);
    const input: cryptoFramework.DataBlob = { data: chunk };
    await this.requireMd().update(input);
  }

  /**
   * 收尾：fsync 落盘 → 摘要 doFinal（digest） → 期望值比对（空/null 视为无比对）→
   * 冲突探测 → rename 去 .part。校验不符不删文件，仅置 sha256Matched=false。
   */
  async finish(expectedSha256: string | null): Promise<PocStagingResult> {
    this.requireOpen('finish');
    const partPath: string = this.partPath;
    try {
      fs.fsyncSync(this.fd);
      fs.closeSync(this.fd);
      this.fd = -1;
      const digest: cryptoFramework.DataBlob = await this.requireMd().digest();
      const sha256Hex: string = pocBytesToHex(digest.data);
      let sha256Matched: boolean = true;
      if (expectedSha256 !== null && expectedSha256 !== '') {
        sha256Matched = sha256Hex === expectedSha256.trim().toLowerCase();
      }
      const existingNames: Set<string> = new Set<string>();
      const listed: string[] = fs.listFileSync(this.dir);
      for (const name of listed) {
        existingNames.add(name);
      }
      const finalName: string = makeConflictFreeName(existingNames, this.fileName);
      const finalPath: string = pocJoinPath(this.dir, finalName);
      fs.renameSync(partPath, finalPath);
      this.opened = false;
      this.md = null;
      const result: PocStagingResult = {
        finalPath: finalPath,
        renamed: finalName !== this.fileName,
        sha256Hex: sha256Hex,
        sha256Matched: sha256Matched
      };
      PocLog.append('staging',
        `finish ${finalPath}${result.renamed ? `（冲突重命名自 ${this.fileName}）` : ''} ` +
        `sha256=${sha256Hex.slice(0, 16)}… matched=${sha256Matched}`);
      return result;
    } catch (err) {
      this.cleanupPart();
      throw new Error(`staging finish 失败: ${(err as Error).message}`);
    }
  }

  /**
   * 失败路径清理：关 fd、删 .part 残件，实例回到未打开态。
   */
  abort(): void {
    if (!this.opened && this.fd < 0) {
      return;
    }
    this.cleanupPart();
    PocLog.append('staging', 'abort 已清理 .part 残件');
  }

  isOpen(): boolean {
    return this.opened;
  }

  private requireOpen(operation: string): void {
    if (!this.opened) {
      throw new Error(`staging 未打开，${operation} 被拒`);
    }
  }

  private requireMd(): cryptoFramework.Md {
    const md: cryptoFramework.Md | null = this.md;
    if (md === null) {
      throw new Error('staging 摘要器缺失（未打开或已收尾）');
    }
    return md;
  }

  private cleanupPart(): void {
    if (this.fd >= 0) {
      try {
        fs.closeSync(this.fd);
      } catch (err) {
        PocLog.append('staging', `close fd 失败: ${(err as Error).message}`);
      }
      this.fd = -1;
    }
    if (this.partPath !== '') {
      try {
        if (fs.accessSync(this.partPath)) {
          fs.unlinkSync(this.partPath);
        }
      } catch (err) {
        PocLog.append('staging', `清理 .part 失败: ${(err as Error).message}`);
      }
    }
    this.opened = false;
    this.md = null;
  }
}
