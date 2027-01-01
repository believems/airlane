/**
 * 出站数据源读块编排（零设备 API 直依）：文件系统经 ChunkReadFs 注入——host
 * 单测内存假实现、设备真实现由装配层以 fileIo 实现。按偏移读定长块，短读
 * 截断返回（守卫归调用方）；句柄开关成对（读抛错时同样关闭），异常上抛。
 */
export interface ChunkReadFs {
  openRead(path: string): number;
  readAt(handle: number, buffer: ArrayBuffer, offset: number, length: number): number;
  close(handle: number): void;
}

/** 按偏移读一块（句柄在 finally 关闭——读失败不留已打开的句柄）。 */
export function readChunkAt(io: ChunkReadFs, path: string, offset: number, length: number): ArrayBuffer {
  const handle: number = io.openRead(path);
  try {
    const buffer: ArrayBuffer = new ArrayBuffer(length);
    const read: number = io.readAt(handle, buffer, offset, length);
    return buffer.slice(0, read);
  } finally {
    io.close(handle);
  }
}
