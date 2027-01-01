import { describe, it, expect } from '@ohos/hypium';
import { ChunkReadFs, readChunkAt } from '../main/ets/core/transfer/ChunkRead';

/**
 * 内存假文件系统：Map<path, 字节> 模拟文件集，句柄表模拟 open/read/close，
 * readError 注入读失败（句柄收尾断言源）。
 */
class MemoryChunkReadFs implements ChunkReadFs {
  files: Map<string, Uint8Array> = new Map();
  openHandles: Set<number> = new Set();
  closedHandles: number[] = [];
  readError: Error | null = null;
  private paths: Map<number, string> = new Map();
  private nextHandle: number = 1;

  openRead(path: string): number {
    if (!this.files.has(path)) {
      throw new Error(`no such file: ${path}`);
    }
    const handle: number = this.nextHandle;
    this.nextHandle += 1;
    this.paths.set(handle, path);
    this.openHandles.add(handle);
    return handle;
  }

  readAt(handle: number, buffer: ArrayBuffer, offset: number, length: number): number {
    if (this.readError !== null) {
      throw this.readError;
    }
    const content: Uint8Array = this.files.get(this.paths.get(handle) ?? '') as Uint8Array;
    const available: number = offset >= content.length ? 0 : content.length - offset;
    const take: number = Math.min(length, available);
    new Uint8Array(buffer).set(content.subarray(offset, offset + take));
    return take;
  }

  close(handle: number): void {
    this.openHandles.delete(handle);
    this.closedHandles.push(handle);
  }

  put(path: string, size: number): void {
    const bytes: Uint8Array = new Uint8Array(size);
    for (let i: number = 0; i < size; i += 1) {
      bytes[i] = i & 0xff;
    }
    this.files.set(path, bytes);
  }
}

/**
 * 出站数据源读块编排单测：按偏移取块、短读截断、读失败时句柄仍关闭
 * （finally 成对收尾）且异常上抛。
 */
export default function chunkReadTest() {
  describe('chunkReadTest', () => {
    it('readChunkAt_readsSliceAtOffsetAndCloses', 0, () => {
      const io: MemoryChunkReadFs = new MemoryChunkReadFs();
      io.put('/data/a.bin', 10);
      const chunk: ArrayBuffer = readChunkAt(io, '/data/a.bin', 3, 4);
      expect(chunk.byteLength).assertEqual(4);
      const view: Uint8Array = new Uint8Array(chunk);
      expect(view[0]).assertEqual(3);
      expect(view[3]).assertEqual(6);
      expect(io.openHandles.size).assertEqual(0);
      expect(io.closedHandles.length).assertEqual(1);
    });

    it('readChunkAt_shortReadTruncates', 0, () => {
      const io: MemoryChunkReadFs = new MemoryChunkReadFs();
      io.put('/data/a.bin', 10);
      const chunk: ArrayBuffer = readChunkAt(io, '/data/a.bin', 8, 4);
      expect(chunk.byteLength).assertEqual(2);
      expect(io.openHandles.size).assertEqual(0);
    });

    it('readChunkAt_readThrows_closesHandleAndRethrows', 0, () => {
      // 读失败：句柄仍关闭（不泄漏），异常上抛给调用方
      const io: MemoryChunkReadFs = new MemoryChunkReadFs();
      io.put('/data/a.bin', 10);
      io.readError = new Error('read refused');
      let caught: Error | null = null;
      try {
        readChunkAt(io, '/data/a.bin', 0, 4);
      } catch (err) {
        caught = err as Error;
      }
      expect(caught !== null).assertTrue();
      expect(caught?.message).assertEqual('read refused');
      expect(io.openHandles.size).assertEqual(0);
      expect(io.closedHandles.length).assertEqual(1);
    });
  });
}
