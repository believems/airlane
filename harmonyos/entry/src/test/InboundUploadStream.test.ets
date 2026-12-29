import { describe, it, expect } from '@ohos/hypium';
import { InboundUploadStream, UploadStreamResult, uploadProgressPercent,
  uploadFeedStalled, UPLOAD_STALL_FAIL_FAST_MS } from '../main/ets/core/transfer/InboundUploadStream';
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

/** 真实时钟延时（毫秒级）：链内锚刷新用例的时钟推进保证。 */
function waitMs(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout((): void => {
      resolve();
    }, ms);
  });
}

/**
 * InboundUploadStream 单测：入站 upload 流式落盘编排（内存 fake fs/摘要注入）
 * ——逐块喂入（每块一次 write 增量摘要复用）、定长完成、超定长/超上限拒收
 * （.part 清理）、sha256 不符标记、零长 body 空喂完成；feed 链停摆检测锚
 * （15s 阈值边界/链内推进刷新/空块不刷/慢传形态不误杀）。真 fs/大文件运行
 * 回归挂真机。settlement 经数组收集器捕获（规避 ArkTS 闭包赋值变量的 never 收窄）。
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

    it('progressCallback_inChainStepGatedSmallFile', 0, async () => {
      // 链内回调：writeChunk 落盘后按步进闸呈报累计字节（feed 后即轮询读陈旧值，
      // 必须链内）；小文件每块跳 ≥5% 步进全数呈报；回调时写盘已发生（writeCalls
      // 与回调数同步）
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const progress: number[] = [];
      const writeCallsAtProgress: number[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.bin', null, 9, 1024,
        (r: UploadStreamResult): void => { results.push(r); },
        (written: number): void => {
          progress.push(written);
          writeCallsAtProgress.push(env.fs.writeCalls);
        });
      await stream.feed(new Uint8Array([1, 2, 3]));
      await stream.feed(new Uint8Array([4, 5, 6]));
      await stream.feed(new Uint8Array([7, 8, 9]));
      expect(progress.join(',')).assertEqual('3,6,9');
      expect(writeCallsAtProgress.join(',')).assertEqual('1,2,3');
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      expect(stream.bytesWritten()).assertEqual(9);
    });

    it('progressCallback_stepGateFivePercent', 0, async () => {
      // 步进闸：跨 ≥5% expectedSize 恰呈报一次——未达步进不报（1%/4%）、恰达
      // 步进即报（5%）、大幅跳步单报（49%）、99 钳收尾报（100 呈报归 settleUpload）
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const progress: number[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'big.bin', null, 1000, 1024,
        (r: UploadStreamResult): void => { results.push(r); },
        (written: number): void => { progress.push(written); });
      await stream.feed(new Uint8Array(10));
      await stream.feed(new Uint8Array(30));
      expect(progress.length).assertEqual(0);
      await stream.feed(new Uint8Array(10));
      expect(progress.join(',')).assertEqual('50');
      await stream.feed(new Uint8Array(440));
      expect(progress.join(',')).assertEqual('50,490');
      await stream.feed(new Uint8Array(10));
      expect(progress.join(',')).assertEqual('50,490');
      await stream.feed(new Uint8Array(500));
      expect(progress.join(',')).assertEqual('50,490,1000');
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      expect(stream.bytesWritten()).assertEqual(1000);
    });

    it('progressCallback_zeroSizeNoIncrementalReport', 0, async () => {
      // 零定长空喂即收尾：不报增量（完成 100 归收尾 settleUpload，设备壳 e2e 钉）
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const progress: number[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'empty.bin', null, 0, 1024,
        (r: UploadStreamResult): void => { results.push(r); },
        (written: number): void => { progress.push(written); });
      await stream.feed(new Uint8Array(0));
      expect(progress.length).assertEqual(0);
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
    });

    it('progressCallback_defaultNullExistingConstructionsUnchanged', 0, async () => {
      // 可选尾参缺省 null：存量 7 参构造零触碰零回退（非零长体无回调亦完成）
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.txt', null, 3, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      await stream.feed(new Uint8Array([1, 2, 3]));
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      expect(stream.bytesWritten()).assertEqual(3);
    });

    it('progressCallback_emptyLeadingChunkNoReport', 0, async () => {
      // 空块 no-op 不报增量（头区独占首包 leftover 长 0 口径保持）
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const progress: number[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.bin', null, 3, 1024,
        (r: UploadStreamResult): void => { results.push(r); },
        (written: number): void => { progress.push(written); });
      await stream.feed(new Uint8Array(0));
      expect(progress.length).assertEqual(0);
      await stream.feed(new Uint8Array([1, 2, 3]));
      expect(progress.join(',')).assertEqual('3');
      expect(results[0].outcome).assertEqual('completed');
    });

    it('uploadProgressPercent_clamp99AndFloor', 0, () => {
      // 百分比单源（对齐 WebShareServer 逐字公式）：floor＋99 钳（100 保留收尾）
      expect(uploadProgressPercent(0, 6)).assertEqual(0);
      expect(uploadProgressPercent(3, 6)).assertEqual(50);
      expect(uploadProgressPercent(5, 6)).assertEqual(83);
      expect(uploadProgressPercent(6, 6)).assertEqual(99);
      // 超量防御钳 99
      expect(uploadProgressPercent(7, 6)).assertEqual(99);
      // 大文件精度（50MB 级）：逐块递增非恒 0
      expect(uploadProgressPercent(1024 * 1024, 50 * 1024 * 1024)).assertEqual(2);
      expect(uploadProgressPercent(25 * 1024 * 1024, 50 * 1024 * 1024)).assertEqual(50);
    });

    it('uploadProgressPercent_zeroExpectedReturnsZero', 0, () => {
      expect(uploadProgressPercent(0, 0)).assertEqual(0);
      expect(uploadProgressPercent(5, 0)).assertEqual(0);
      expect(uploadProgressPercent(5, -1)).assertEqual(0);
    });

    it('emptyLeadingChunk_noOpThenRealChunksComplete', 0, async () => {
      // 头区独占首包 leftover 长 0：空块跳过写盘/摘要（防 md.update 空数据 401
      // 首块即 500），不结算不计数；后续实块逐块落盘达定长收尾
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.bin', null, 6, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      await stream.feed(new Uint8Array(0));
      expect(results.length).assertEqual(0);
      expect(stream.bytesWritten()).assertEqual(0);
      expect(env.fs.writeCalls).assertEqual(0);
      await stream.feed(new Uint8Array([1, 2, 3]));
      await stream.feed(new Uint8Array([4, 5, 6]));
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      expect(stream.bytesWritten()).assertEqual(6);
      expect(env.fs.writeCalls).assertEqual(2);
    });

    it('uploadFeedStalled_fifteenSecondBoundary', 0, () => {
      // 钉值 15000（15s 快速失败阈值；300s 空闲回收为保底层不在本函数面）
      expect(UPLOAD_STALL_FAIL_FAST_MS).assertEqual(15000);
      // 14999ms 未停摆 / 15000ms 恰停摆（>= 边界）
      expect(uploadFeedStalled(1000, 15999)).assertFalse();
      expect(uploadFeedStalled(1000, 16000)).assertTrue();
      // 非零锚点同型：now-锚差值判定
      expect(uploadFeedStalled(5000, 19999)).assertFalse();
      expect(uploadFeedStalled(5000, 20000)).assertTrue();
      // 慢传刷新语义：锚持续推进（now-锚差恒小于阈值）任一时刻不判停摆——
      // 绝对时刻多晚无所谓，判定只看差值
      expect(uploadFeedStalled(999000, 999000 + UPLOAD_STALL_FAIL_FAST_MS - 1)).assertFalse();
      expect(uploadFeedStalled(999000, 999000 + UPLOAD_STALL_FAIL_FAST_MS)).assertTrue();
    });

    it('stallAnchor_refreshesOnChainProgressOnly', 0, async () => {
      // 锚＝链内写盘推进刷新：实块推进锚严格增大（真实延时保证时钟推进）；
      // 空块跳写不刷新（锚严格不变＝无进展不计活动）；expectedBytes 暴露定长
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'a.bin', null, 6, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      expect(stream.expectedBytes()).assertEqual(6);
      const anchor0: number = stream.lastActivityAt();
      await stream.feed(new Uint8Array(0));
      expect(stream.lastActivityAt()).assertEqual(anchor0);
      await waitMs(3);
      await stream.feed(new Uint8Array([1, 2, 3]));
      expect(stream.lastActivityAt() > anchor0).assertTrue();
      const anchor1: number = stream.lastActivityAt();
      await waitMs(3);
      await stream.feed(new Uint8Array([4, 5, 6]));
      expect(stream.lastActivityAt() > anchor1).assertTrue();
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      expect(stream.bytesWritten()).assertEqual(6);
    });

    it('stallAnchor_slowStreamNeverStalledWhileProgressing', 0, async () => {
      // 正常流零扰动（慢传形态）：分批喂入（批间真实延时＝慢速推进），每批
      // 落盘后锚刷新——任意喂入后即刻判定未停摆；收满后 written==expected
      // （服务器侧收尾窗守卫素材：fsync/摘要收尾非停摆，ServerGate 矩阵钉）
      const env: MemoryEnv = new MemoryEnv();
      const results: UploadStreamResult[] = [];
      const stream: InboundUploadStream = new InboundUploadStream(env, '/dir', 'slow.bin', null, 12, 1024,
        (r: UploadStreamResult): void => { results.push(r); });
      for (let i: number = 0; i < 4; i++) {
        await waitMs(3);
        await stream.feed(new Uint8Array(3));
        expect(uploadFeedStalled(stream.lastActivityAt(), Date.now())).assertFalse();
      }
      expect(results.length).assertEqual(1);
      expect(results[0].outcome).assertEqual('completed');
      expect(stream.bytesWritten()).assertEqual(12);
      expect(stream.bytesWritten() >= stream.expectedBytes()).assertTrue();
    });
  });
}
