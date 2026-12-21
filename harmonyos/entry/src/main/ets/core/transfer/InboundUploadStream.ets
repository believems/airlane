/**
 * 入站 upload 流式落盘编排（core 逻辑层，零设备 API 直依）：逐块喂入
 * Staging.writeChunk（增量摘要复用），按定长完成收尾，超定长/超总量上限拒收
 * 并清理 .part；settlement 经注入回调呈报（completed/oversize/error）。
 * 文件系统/摘要经 StagingEnv 注入——host 内存假实现可验，设备真实现
 * netstack/DeviceStagingEnv 同构。真 fs/大文件运行回归挂真机。
 */
import { Staging, StagingEnv, StagingResult } from './Staging';

export interface UploadStreamResult {
  outcome: 'completed' | 'oversize' | 'error';
  staging: StagingResult | null;
  errorText: string;
}

export class InboundUploadStream {
  private staging: Staging;
  private expectedSize: number;
  private maxBytes: number;
  private expectedSha256: string | null;
  private chain: Promise<void>;
  private written: number = 0;
  private settled: boolean = false;
  private onSettled: (result: UploadStreamResult) => void;

  constructor(env: StagingEnv, dir: string, fileName: string, expectedSha256: string | null,
    expectedSize: number, maxBytes: number, onSettled: (result: UploadStreamResult) => void) {
    this.staging = new Staging(env);
    this.expectedSize = expectedSize;
    this.maxBytes = maxBytes;
    this.expectedSha256 = expectedSha256;
    this.onSettled = onSettled;
    this.chain = this.staging.openStaging(dir, fileName);
  }

  /**
   * 喂入一块 body：串行链追加 writeChunk（增量摘要复用），累计达定长即
   * finish 收尾；超定长/超总量上限→拒收清 .part；写盘/收尾异常→error 清 .part。
   * 返回串行链 Promise（host 测试可 await 逐块落地；设备侧事件回调火忘）。
   */
  feed(chunk: Uint8Array): Promise<void> {
    this.chain = this.chain.then(async (): Promise<void> => {
      if (this.settled) {
        return;
      }
      if (this.written + chunk.length > this.expectedSize || this.written + chunk.length > this.maxBytes) {
        const oversize: UploadStreamResult = { outcome: 'oversize', staging: null, errorText: 'upload body 超出定长或总量上限' };
        this.settle(oversize);
        return;
      }
      await this.staging.writeChunk(chunk);
      this.written += chunk.length;
      if (this.written >= this.expectedSize) {
        const staged: StagingResult = await this.staging.finish(this.expectedSha256);
        const completed: UploadStreamResult = { outcome: 'completed', staging: staged, errorText: '' };
        this.settle(completed);
      }
    }).catch((err: Error): void => {
      const failed: UploadStreamResult = { outcome: 'error', staging: null, errorText: (err as Error).message };
      this.settle(failed);
    });
    return this.chain;
  }

  bytesWritten(): number {
    return this.written;
  }

  /** 连接中途断开/错误：清 .part 残件，实例归收尾态（不再喂入）。 */
  abort(): void {
    if (this.settled) {
      return;
    }
    this.settled = true;
    this.staging.abort();
  }

  private settle(result: UploadStreamResult): void {
    if (this.settled) {
      return;
    }
    this.settled = true;
    if (result.outcome !== 'completed') {
      this.staging.abort();
    }
    this.onSettled(result);
  }
}
