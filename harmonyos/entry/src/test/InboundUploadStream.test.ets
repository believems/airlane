import { describe, it, expect } from '@ohos/hypium';
import { InboundUploadStream, UploadStreamResult } from '../main/ets/core/transfer/InboundUploadStream';
import { StagingDigest, StagingEnv, StagingFs } from '../main/ets/core/transfer/Staging';

/**
 * 内存 fake 文件系统：Map<path, ArrayBuffer> 模拟文件集、句柄表模拟
 * openWrite/write/sync/close；writeCalls 计数钉「逐块喂入」（每块一次 write，
 * 非全量 concat 一次写）。
 */
class MemoryFs implements StagingFs {
  files: Map<string, ArrayBuffer> = new Map();
  dirs: Set<string> = new Set();
  writeCalls: number = 0;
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
    this.writeCalls += 1;
    const path: string | undefined = this.handles.get(handle);
    if (path === undefined) {
      throw new Error(`fake fs: 未知句柄 ${handle}`);
    }
    const old: ArrayBuffer | undefined = this.files.get(path);
    const previous: ArrayBuffer = old === undefined ? new ArrayBuffer(0) : old;
    const combined: ArrayBuffer = new ArrayBuffer(previous.byteLength + data.byteLength);
    const view: Uint8Array = new Uint8Array(combined);
    view.set(new Uint8Array(previous), 0);
    view.set(new Uint8Array(data), previous.byteLength);
    this.files.set(path, combined);
  }

  sync(handle: number): void {
    if (!this.handles.has(handle)) {
      throw new Error(`fake fs: 未知句柄 ${handle}`);
    }
  }

  close(handle: number): void {
    this.handles.delete(handle);
  }

  rename(from: string, to: string): void {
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
}

/** 确定性假摘要：写入字节累加和（mod 256）映射 32 字节「摘要」。 */
class MemoryDigest implements StagingDigest {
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

class MemoryEnv implements StagingEnv {
  fs: MemoryFs = new MemoryFs();

  createDigest(): StagingDigest {
    return new MemoryDigest();
  }
}

/**
 * InboundUploadStream 单测：入站 upload 流式落盘编排（内存 fake fs/摘要注入）
 * ——逐块喂入（每块一次 write 增量摘要复用）、定长完成、超定长/超上限拒收
 * （.part 清理）、sha256 不符标记、零长 body 空喂完成。真 fs/大文件运行回归挂真机。
 * settlement 经数组收集器捕获（规避 ArkTS 闭包赋值变量的 never 收窄）。
 */
export default function inboundUploadStreamTest() {
  describe('InboundUploadStreamTest', () => {
    it('streamsChunksIncrementally_completesAtDeclaredSize', 0, async () => {
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.txt', null, 6, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      await stream.feed(new Uint8Array([1, 2, 3]));
      await stream.feed(new Uint8Array([4, 5, 6]));
      expect(results.length).assertEqual(1);
      const result: UploadStreamResult = results[0];
      expect(result.outcome).assertEqual('completed');
      expect(result.staging === null).assertFalse();
      // 逐块喂入：两块各一次 write（非全量 concat 一次写）
      expect(env.fs.writeCalls).assertEqual(2);
      expect(stream.bytesWritten()).assertEqual(6);
      // 落盘内容 = 两块拼接，finalPath 去 .part
      if (result.staging !== null) {
        expect(result.staging.finalPath).assertEqual('/dir/a.txt');
        expect(result.staging.sha256Matched).assertTrue();
        const saved: ArrayBuffer | undefined = env.fs.files.get('/dir/a.txt');
        expect(saved === undefined).assertFalse();
        if (saved !== undefined) {
          const bytes: Uint8Array = new Uint8Array(saved);
          expect(bytes.length).assertEqual(6);
          expect(bytes[0]).assertEqual(1);
          expect(bytes[5]).assertEqual(6);
        }
      }
    });

    it('oversizeBeyondDeclaredLength_rejectedAndCleansPart', 0, async () => {
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.txt', null, 3, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      // 单块 4B 超定长 3B→拒收
      await stream.feed(new Uint8Array([1, 2, 3, 4]));
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('oversize');
      // .part 残件清理
      expect(env.fs.exists('/dir/a.txt.part')).assertFalse();
    });

    it('maxBytesCap_rejected', 0, async () => {
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      // 定长 100 但总量上限 4：喂 5B 超上限→拒收（恶意无限 body 撑爆防护）
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.txt', null, 100, 4,
        (r: UploadStreamResult): void => { results.push(r); });
      await stream.feed(new Uint8Array([1, 2, 3, 4, 5]));
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('oversize');
    });

    it('sha256Mismatch_marksNotMatched', 0, async () => {
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.txt', 'deadbeef', 3, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      await stream.feed(new Uint8Array([1, 2, 3]));
      expect(results.length).assertEqual(1);
      const result: UploadStreamResult = results[0];
      expect(result.outcome).assertEqual('completed');
      // 校验不符不删文件仅标记（422 语义归路由层）
      if (result.staging !== null) {
        expect(result.staging.sha256Matched).assertFalse();
      }
      expect(env.fs.exists('/dir/a.txt')).assertTrue();
    });

    it('zeroSize_completesOnEmptyFeed', 0, async () => {
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'empty.bin', null, 0, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      await stream.feed(new Uint8Array(0));
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      expect(stream.bytesWritten()).assertEqual(0);
    });
  });
}
