/**
 * staging 落盘引擎（编排层，零设备 API 直依）：文件系统与摘要经 StagingEnv
 * 注入——host 单测内存假实现、设备真实现 netstack/DeviceStagingEnv 同构。
 * 链路：.part 流式写 → fsync → sha256 摘要比对（不符=标记不删文件，422 语义
 * 归路由层）→ 同名冲突探测「stem (N).ext」→ 原子改名去 .part；
 * abort 与 finish 内部异常均清理 .part 残件。
 * 一次 openStaging 对应一次 finish/abort，收尾后实例拒复用。
 */
import { bytesToHex } from '../identity/Fingerprint';

const STAGING_PART_SUFFIX = '.part';
const STAGING_MAX_COLLISION_PROBES = 10000;

/**
 * 文件系统注入面：staging 编排所需的最小文件操作集
 * （句柄式 openWrite/write/sync/close，路径式 exists/mkdir/listNames/rename/unlink）。
 */
export interface StagingFs {
  exists(path: string): boolean;
  mkdir(path: string): void;
  listNames(dir: string): string[];
  openWrite(path: string): number;
  write(handle: number, data: ArrayBuffer): void;
  sync(handle: number): void;
  close(handle: number): void;
  rename(from: string, to: string): void;
  unlink(path: string): void;
}

/** 摘要注入面：增量 update + 一次性 digest（SHA-256 语义由实现承载）。 */
export interface StagingDigest {
  update(data: Uint8Array): Promise<void>;
  digest(): Promise<Uint8Array>;
}

/** 环境聚合：host 假实现/设备真实现同构注入。 */
export interface StagingEnv {
  fs: StagingFs;
  createDigest(): StagingDigest;
}

export interface StagingResult {
  finalPath: string;
  renamed: boolean;
  sha256Hex: string;
  sha256Matched: boolean;
}

function joinPath(dir: string, name: string): string {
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
  for (let n = 1; n <= STAGING_MAX_COLLISION_PROBES; n++) {
    const candidate: string = `${stem} (${n})${extWithDot}`;
    if (!existingNames.has(candidate)) {
      return candidate;
    }
  }
  throw new Error(`冲突重命名探测超限（>${STAGING_MAX_COLLISION_PROBES}）: ${fileName}`);
}

/**
 * sha256 期望比对容错单源（Staging.finish 与路由层 422 判定共用）：
 * expected 为 null/空串=无期望无比对恒 true；非空→双侧 trim+lowercase 比对。
 */
export function sha256ExpectationMatches(actualHex: string, expected: string | null): boolean {
  if (expected === null || expected === '') {
    return true;
  }
  return actualHex.trim().toLowerCase() === expected.trim().toLowerCase();
}

/**
 * staging 落盘编排：openStaging → writeChunk×N → finish（可带期望 sha256）。
 * 校验不符不删文件仅置 sha256Matched=false；失败路径（abort/finish 内部异常）
 * 清理 .part 残件；收尾后实例拒复用（一次 open 对应一次 finish/abort）。
 */
export class Staging {
  private env: StagingEnv;
  private handle: number = -1;
  private digest: StagingDigest | null = null;
  private dir: string = '';
  private fileName: string = '';
  private partPath: string = '';
  private opened: boolean = false;
  private spent: boolean = false;

  constructor(env: StagingEnv) {
    this.env = env;
  }

  async openStaging(dir: string, fileName: string): Promise<void> {
    if (this.opened) {
      throw new Error('staging 已打开，不可重复 open');
    }
    if (this.spent) {
      throw new Error('staging 已收尾，实例不可重复 open');
    }
    if (!this.env.fs.exists(dir)) {
      this.env.fs.mkdir(dir);
    }
    this.dir = dir;
    this.fileName = fileName;
    this.partPath = joinPath(dir, `${fileName}${STAGING_PART_SUFFIX}`);
    this.handle = this.env.fs.openWrite(this.partPath);
    this.digest = this.env.createDigest();
    this.opened = true;
  }

  async writeChunk(chunk: Uint8Array): Promise<void> {
    this.requireOpen('writeChunk');
    // 独立拷贝规避 Uint8Array 视图（byteOffset/共享 buffer）直接落盘的越界写；
    // 摘要更新同喂 byteOffset-0 拷贝——cryptoFramework md.update 对非零 byteOffset
    // 视图抛异常（真机 upload 首块即 500 根因），与 fs.write 同保护。
    const buffer: ArrayBuffer = new ArrayBuffer(chunk.byteLength);
    const view: Uint8Array = new Uint8Array(buffer);
    view.set(chunk);
    this.env.fs.write(this.handle, buffer);
    await this.requireDigest().update(view);
  }

  /**
   * 收尾：fsync 落盘 → 摘要 digest → 期望值比对（单源 sha256ExpectationMatches）
   * → 冲突探测 → rename 去 .part。校验不符不删文件，仅置 sha256Matched=false。
   */
  async finish(expectedSha256: string | null): Promise<StagingResult> {
    this.requireOpen('finish');
    const partPath: string = this.partPath;
    try {
      this.env.fs.sync(this.handle);
      this.env.fs.close(this.handle);
      this.handle = -1;
      const digestBytes: Uint8Array = await this.requireDigest().digest();
      const sha256Hex: string = bytesToHex(digestBytes);
      const sha256Matched: boolean = sha256ExpectationMatches(sha256Hex, expectedSha256);
      const existingNames: Set<string> = new Set<string>();
      const listed: string[] = this.env.fs.listNames(this.dir);
      for (const name of listed) {
        existingNames.add(name);
      }
      const finalName: string = makeConflictFreeName(existingNames, this.fileName);
      const finalPath: string = joinPath(this.dir, finalName);
      this.env.fs.rename(partPath, finalPath);
      this.opened = false;
      this.spent = true;
      this.digest = null;
      const result: StagingResult = {
        finalPath: finalPath,
        renamed: finalName !== this.fileName,
        sha256Hex: sha256Hex,
        sha256Matched: sha256Matched
      };
      return result;
    } catch (err) {
      this.cleanupPart();
      throw new Error(`staging finish 失败: ${(err as Error).message}`);
    }
  }

  /** 失败路径清理：关句柄、删 .part 残件，实例归收尾态（拒复用）。 */
  abort(): void {
    if (!this.opened && this.handle < 0) {
      return;
    }
    this.cleanupPart();
  }

  isOpen(): boolean {
    return this.opened;
  }

  private requireOpen(operation: string): void {
    if (!this.opened) {
      throw new Error(`staging 未打开，${operation} 被拒`);
    }
  }

  private requireDigest(): StagingDigest {
    const digest: StagingDigest | null = this.digest;
    if (digest === null) {
      throw new Error('staging 摘要器缺失（未打开或已收尾）');
    }
    return digest;
  }

  /**
   * 残件清理尽力而为：close/unlink 失败不阻断清理流程
   * （finish 异常路径的主错误照常上抛）。
   */
  private cleanupPart(): void {
    if (this.handle >= 0) {
      try {
        this.env.fs.close(this.handle);
      } catch (err) {
        // 句柄关闭失败继续删残件
      }
      this.handle = -1;
    }
    if (this.partPath !== '') {
      try {
        if (this.env.fs.exists(this.partPath)) {
          this.env.fs.unlink(this.partPath);
        }
      } catch (err) {
        // 残件删除失败不再上抛（清理尽力而为）
      }
    }
    this.opened = false;
    this.spent = true;
    this.digest = null;
  }
}