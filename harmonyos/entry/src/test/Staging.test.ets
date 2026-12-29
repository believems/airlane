import { describe, it, expect } from '@ohos/hypium';
import { makeConflictFreeName, sha256ExpectationMatches, Staging, StagingDigest, StagingEnv,
  StagingFs, StagingResult } from '../main/ets/core/transfer/Staging';
import { bytesToHex } from '../main/ets/core/identity/Fingerprint';

function nameSet(names: string[]): Set<string> {
  const set: Set<string> = new Set<string>();
  for (const name of names) {
    set.add(name);
  }
  return set;
}

/**
 * 内存 fake 文件系统：Map<path, ArrayBuffer> 模拟文件集、Set 模拟目录集、
 * 句柄表模拟 openWrite/write/sync/close；failRename 注入 rename 故障
 * （R5 finish 内部异常路径）。
 */
class MemoryStagingFs implements StagingFs {
  files: Map<string, ArrayBuffer> = new Map();
  dirs: Set<string> = new Set();
  failRename: boolean = false;
  private handles: Map<number, string> = new Map();
  private nextHandle: number = 1;

  exists(path: string): boolean {
    return this.files.has(path) || this.dirs.has(path);
  }

  mkdir(path: string): void {
    this.dirs.add(path);
  }

  listNames(dir: string): string[] {
    const names: string[] = [];
    this.files.forEach((value: ArrayBuffer, key: string): void => {
      const slash: number = key.lastIndexOf('/');
      const parent: string = slash >= 0 ? key.substring(0, slash) : '';
      if (parent === dir) {
        names.push(slash >= 0 ? key.substring(slash + 1) : key);
      }
    });
    return names;
  }

  openWrite(path: string): number {
    this.files.set(path, new ArrayBuffer(0));
    const handle: number = this.nextHandle;
    this.nextHandle += 1;
    this.handles.set(handle, path);
    return handle;
  }

  write(handle: number, data: ArrayBuffer): void {
    const path: string = this.requireHandle(handle);
    const old: ArrayBuffer | undefined = this.files.get(path);
    const previous: ArrayBuffer = old === undefined ? new ArrayBuffer(0) : old;
    const combined: ArrayBuffer = new ArrayBuffer(previous.byteLength + data.byteLength);
    const view: Uint8Array = new Uint8Array(combined);
    view.set(new Uint8Array(previous), 0);
    view.set(new Uint8Array(data), previous.byteLength);
    this.files.set(path, combined);
  }

  sync(handle: number): void {
    this.requireHandle(handle);
  }

  close(handle: number): void {
    this.requireHandle(handle);
    this.handles.delete(handle);
  }

  rename(from: string, to: string): void {
    if (this.failRename) {
      throw new Error('fake fs: rename 故障注入');
    }
    const data: ArrayBuffer | undefined = this.files.get(from);
    if (data === undefined) {
      throw new Error(`fake fs: rename 源不存在 ${from}`);
    }
    this.files.delete(from);
    this.files.set(to, data);
  }

  unlink(path: string): void {
    this.files.delete(path);
  }

  private requireHandle(handle: number): string {
    const path: string | undefined = this.handles.get(handle);
    if (path === undefined) {
      throw new Error(`fake fs: 未知句柄 ${handle}`);
    }
    return path;
  }
}

/**
 * 确定性假摘要：写入字节累加和（mod 256）映射 32 字节「摘要」
 * digest[i]=(sum+i)&0xff——host 可复算期望 hex，设备真实现归
 * netstack/DeviceStagingEnv（cryptoFramework）。
 */
class MemoryStagingDigest implements StagingDigest {
  private sum: number = 0;

  async update(data: Uint8Array): Promise<void> {
    for (let i = 0; i < data.length; i++) {
      this.sum = (this.sum + data[i]) & 0xff;
    }
  }

  async digest(): Promise<Uint8Array> {
    const out: Uint8Array = new Uint8Array(32);
    for (let i = 0; i < 32; i++) {
      out[i] = (this.sum + i) & 0xff;
    }
    return out;
  }
}

class MemoryStagingEnv implements StagingEnv {
  fs: MemoryStagingFs = new MemoryStagingFs();

  createDigest(): StagingDigest {
    return new MemoryStagingDigest();
  }
}

/**
 * 录 byteOffset 假摘要：记录每次 update 收到的 Uint8Array byteOffset 与内容。
 * 设备 cryptoFramework md.update 对非零 byteOffset 视图抛异常（真机 upload 首块
 * 500 根因）——host 以「digest 必收 byteOffset-0 视图」断言钉死 writeChunk 拷贝保护。
 */
class RecordingOffsetDigest implements StagingDigest {
  offsets: number[] = [];
  contents: number[][] = [];

  async update(data: Uint8Array): Promise<void> {
    this.offsets.push(data.byteOffset);
    const bytes: number[] = [];
    for (let i = 0; i < data.length; i++) {
      bytes.push(data[i]);
    }
    this.contents.push(bytes);
  }

  async digest(): Promise<Uint8Array> {
    return new Uint8Array(32);
  }
}

class RecordingOffsetEnv implements StagingEnv {
  fs: MemoryStagingFs = new MemoryStagingFs();
  digest: RecordingOffsetDigest = new RecordingOffsetDigest();

  createDigest(): StagingDigest {
    return this.digest;
  }
}

/** 与假摘要同口径复算期望 hex（测试独立构造，不经被测代码）。 */
function fakeSha256Hex(parts: Uint8Array[]): string {
  let sum: number = 0;
  for (const part of parts) {
    for (let i = 0; i < part.length; i++) {
      sum = (sum + part[i]) & 0xff;
    }
  }
  const out: Uint8Array = new Uint8Array(32);
  for (let i = 0; i < 32; i++) {
    out[i] = (sum + i) & 0xff;
  }
  return bytesToHex(out);
}

/**
 * Staging 单测：冲突重命名纯函数（7 项断言保锚）+ 落盘编排全路径
 * （内存 fake 文件系统/摘要注入）：happy path、sha256 不符保留文件、
 * 期望值大小写容错、abort 清 .part、finish 异常清 .part、终态后实例拒复用。
 */
export default function stagingTest() {
  describe('StagingTest', () => {
    it('noConflict_returnsOriginalName', 0, () => {
      // 无冲突：原名直返
      const names: Set<string> = nameSet(['other.txt', 'b.jpg']);
      expect(makeConflictFreeName(names, 'a.txt')).assertEqual('a.txt');
    });

    it('singleConflict_appendsOne', 0, () => {
      // 单同名冲突：stem (1).ext
      const names: Set<string> = nameSet(['photo.jpg']);
      expect(makeConflictFreeName(names, 'photo.jpg')).assertEqual('photo (1).jpg');
    });

    it('chainedConflict_findsFirstFreeSlot', 0, () => {
      // 连环冲突：stem (1)/(2) 已占，取首个不存在的 stem (3).ext
      const names: Set<string> = nameSet(['a.txt', 'a (1).txt', 'a (2).txt']);
      expect(makeConflictFreeName(names, 'a.txt')).assertEqual('a (3).txt');
    });

    it('noExtension_wholeNameAsStem', 0, () => {
      // 无扩展名：整名作 stem
      const names: Set<string> = nameSet(['README']);
      expect(makeConflictFreeName(names, 'README')).assertEqual('README (1)');
      // 点前缀隐藏文件（点在首位）不视作扩展名分隔
      const hidden: Set<string> = nameSet(['.gitignore']);
      expect(makeConflictFreeName(hidden, '.gitignore')).assertEqual('.gitignore (1)');
    });

    it('multiDot_lastDotSplitsStemAndExt', 0, () => {
      // 多点文件：末点切分，stem 含中段
      const names: Set<string> = nameSet(['archive.tar.gz']);
      expect(makeConflictFreeName(names, 'archive.tar.gz')).assertEqual('archive.tar (1).gz');
    });

    it('emptySet_returnsOriginalName', 0, () => {
      // 空集合：必然无冲突
      const names: Set<string> = nameSet([]);
      expect(makeConflictFreeName(names, 'anything.bin')).assertEqual('anything.bin');
    });

    it('conflictCandidates_doNotCollideWithEachOther', 0, () => {
      // 探测连续性：依次对同名文件求名，产出 (1)(2)(3) 互不碰撞
      const names: Set<string> = nameSet(['doc.pdf']);
      const first: string = makeConflictFreeName(names, 'doc.pdf');
      expect(first).assertEqual('doc (1).pdf');
      names.add(first);
      const second: string = makeConflictFreeName(names, 'doc.pdf');
      expect(second).assertEqual('doc (2).pdf');
      names.add(second);
      const third: string = makeConflictFreeName(names, 'doc.pdf');
      expect(third).assertEqual('doc (3).pdf');
    });

    it('happyPath_partToFinal', 0, async () => {
      const env: MemoryStagingEnv = new MemoryStagingEnv();
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'a.txt');
      expect(staging.isOpen()).assertTrue();
      // 目录自动创建 + .part 残件在写期存在
      expect(env.fs.dirs.has('/dl')).assertTrue();
      expect(env.fs.exists('/dl/a.txt.part')).assertTrue();
      const c1: Uint8Array = new Uint8Array([1, 2, 3]);
      const c2: Uint8Array = new Uint8Array([4, 5]);
      const c3: Uint8Array = new Uint8Array([6]);
      await staging.writeChunk(c1);
      await staging.writeChunk(c2);
      await staging.writeChunk(c3);
      const result: StagingResult = await staging.finish(null);
      expect(result.finalPath).assertEqual('/dl/a.txt');
      expect(result.renamed).assertFalse();
      expect(result.sha256Matched).assertTrue();
      expect(result.sha256Hex).assertEqual(fakeSha256Hex([c1, c2, c3]));
      // 原子改名：最终文件在、.part 消失、实例关闭
      expect(env.fs.exists('/dl/a.txt')).assertTrue();
      expect(env.fs.exists('/dl/a.txt.part')).assertFalse();
      expect(staging.isOpen()).assertFalse();
      // 落盘内容=三块顺序拼接原样
      const stored: ArrayBuffer | undefined = env.fs.files.get('/dl/a.txt');
      expect(stored === undefined).assertFalse();
      const bytes: Uint8Array = new Uint8Array(stored as ArrayBuffer);
      expect(bytes.length).assertEqual(6);
      expect(bytes[0]).assertEqual(1);
      expect(bytes[5]).assertEqual(6);
    });

    it('sha256Mismatch_keepsFile', 0, async () => {
      const env: MemoryStagingEnv = new MemoryStagingEnv();
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'b.txt');
      const chunk: Uint8Array = new Uint8Array([9]);
      await staging.writeChunk(chunk);
      const result: StagingResult = await staging.finish('ff'.repeat(32));
      // 校验不符仅标记，不删文件（422 语义归路由层）
      expect(result.sha256Matched).assertFalse();
      expect(result.sha256Hex).assertEqual(fakeSha256Hex([chunk]));
      expect(env.fs.exists(result.finalPath)).assertTrue();
      expect(env.fs.exists('/dl/b.txt.part')).assertFalse();
    });

    it('expectedCaseInsensitive', 0, async () => {
      const env: MemoryStagingEnv = new MemoryStagingEnv();
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'c.txt');
      const chunk: Uint8Array = new Uint8Array([7, 8]);
      await staging.writeChunk(chunk);
      // 期望值大写 hex+首尾空白→双侧 trim+lowercase 后吻合
      const expected: string = ` ${fakeSha256Hex([chunk]).toUpperCase()} `;
      const result: StagingResult = await staging.finish(expected);
      expect(result.sha256Matched).assertTrue();
      // 比对容错单源直测：null/空期望=无比对恒 true
      expect(sha256ExpectationMatches('ab', null)).assertTrue();
      expect(sha256ExpectationMatches('ab', '')).assertTrue();
      expect(sha256ExpectationMatches(' AB ', 'ab')).assertTrue();
      expect(sha256ExpectationMatches('ab', 'cd')).assertFalse();
    });

    it('abort_cleansPart', 0, async () => {
      const env: MemoryStagingEnv = new MemoryStagingEnv();
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'd.txt');
      await staging.writeChunk(new Uint8Array([1]));
      staging.abort();
      expect(env.fs.exists('/dl/d.txt.part')).assertFalse();
      expect(env.fs.exists('/dl/d.txt')).assertFalse();
      expect(staging.isOpen()).assertFalse();
    });

    it('finishFailure_cleansPart', 0, async () => {
      const env: MemoryStagingEnv = new MemoryStagingEnv();
      env.fs.failRename = true;
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'e.txt');
      await staging.writeChunk(new Uint8Array([2]));
      let message: string = '';
      try {
        await staging.finish(null);
      } catch (err) {
        message = (err as Error).message;
      }
      // finish 内部异常（rename 抛错）上抛且 .part 残件已清理
      expect(message.indexOf('staging finish 失败') >= 0).assertTrue();
      expect(env.fs.exists('/dl/e.txt.part')).assertFalse();
      expect(env.fs.exists('/dl/e.txt')).assertFalse();
      expect(staging.isOpen()).assertFalse();
    });

    it('reopenAfterFinish_rejected', 0, async () => {
      const env: MemoryStagingEnv = new MemoryStagingEnv();
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'f.txt');
      await staging.writeChunk(new Uint8Array([3]));
      await staging.finish(null);
      // 一次 open 对应一次 finish/abort：终态后同实例拒复用
      let reopenMessage: string = '';
      try {
        await staging.openStaging('/dl', 'g.txt');
      } catch (err) {
        reopenMessage = (err as Error).message;
      }
      expect(reopenMessage.indexOf('不可重复') >= 0).assertTrue();
      expect(staging.isOpen()).assertFalse();
      // 终态后写入同样被拒
      let writeMessage: string = '';
      try {
        await staging.writeChunk(new Uint8Array([4]));
      } catch (err) {
        writeMessage = (err as Error).message;
      }
      expect(writeMessage.indexOf('未打开') >= 0).assertTrue();
    });

    it('conflictRename_orchestration', 0, async () => {
      const env: MemoryStagingEnv = new MemoryStagingEnv();
      // 预置同名文件：finish 冲突探测走「stem (1).ext」
      env.fs.files.set('/dl/h.txt', new ArrayBuffer(0));
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'h.txt');
      await staging.writeChunk(new Uint8Array([5]));
      const result: StagingResult = await staging.finish(null);
      expect(result.finalPath).assertEqual('/dl/h (1).txt');
      expect(result.renamed).assertTrue();
      expect(env.fs.exists('/dl/h.txt')).assertTrue();
      expect(env.fs.exists('/dl/h (1).txt')).assertTrue();
      expect(env.fs.exists('/dl/h.txt.part')).assertFalse();
    });

    it('writeChunk_byteOffsetView_digestGetsZeroOffsetCopy', 0, async () => {
      // 真机 upload 首块即 500 根因保锚：喂入 byteOffset≠0 视图（subarray 形态，
      // 同 HttpServerSubset leftover=full.subarray(headerEnd)），digest 必收
      // byteOffset-0 拷贝且内容一致（cryptoFramework md.update 非零 byteOffset 抛异常）。
      const env: RecordingOffsetEnv = new RecordingOffsetEnv();
      const staging: Staging = new Staging(env);
      await staging.openStaging('/dl', 'v.bin');
      const backing: Uint8Array = new Uint8Array([9, 9, 1, 2, 3, 4, 9, 9]);
      const view: Uint8Array = backing.subarray(2, 6); // byteOffset=2, [1,2,3,4]
      expect(view.byteOffset > 0).assertTrue();
      await staging.writeChunk(view);
      expect(env.digest.offsets.length).assertEqual(1);
      expect(env.digest.offsets[0]).assertEqual(0);
      expect(env.digest.contents[0].join(',')).assertEqual('1,2,3,4');
      // 落盘内容亦为视图内容（非底层缓冲全量）
      const written: ArrayBuffer | undefined = env.fs.files.get('/dl/v.bin.part');
      expect(written === undefined).assertFalse();
      if (written !== undefined) {
        expect(new Uint8Array(written).join(',')).assertEqual('1,2,3,4');
      }
    });
  });
}