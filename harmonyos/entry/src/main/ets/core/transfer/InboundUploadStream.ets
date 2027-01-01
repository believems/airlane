/**
 * 入站 upload 流式落盘编排（core 逻辑层，零设备 API 直依，Web 分享域承载）：
 * 逐块喂入 Staging.writeChunk（增量摘要复用），按定长完成收尾，超定长/超总量
 * 上限拒收并清理 .part；settlement 经注入回调呈报（completed/oversize/error）；
 * 增量进度经可选链内回调呈报已写字节（百分比换算单源 uploadProgressPercent，
 * 呈报频次为 ≥5% 步进闸 progressStepReached——每 chunk 呈报不设）。
 * 文件系统/摘要经 StagingEnv 注入——host 内存假实现可验，设备真实现
 * netstack/DeviceStagingEnv 同构。真 fs/大文件运行回归挂真机。
 * LocalSend TLS 通道的入站落盘与停摆/空闲/断连终态归 C++ 传输底座（host 单测
 * 钉边界）。
 */
import { Staging, StagingEnv, StagingResult } from './Staging';

export interface UploadStreamResult {
  outcome: 'completed' | 'oversize' | 'error';
  staging: StagingResult | null;
  errorText: string;
}

/**
 * 增量进度百分比单源：99 钳（100 保留给收尾 sha256 校验后）；零/负定长
 * 返回 0（空喂即收尾不报增量）。事件级节流由 TransferMachine 既有 100ms 闸
 * 承载，链内呈报频次由步进闸（UPLOAD_PROGRESS_STEP_PERCENT）承载。
 */
export function uploadProgressPercent(written: number, expectedSize: number): number {
  if (expectedSize <= 0) {
    return 0;
  }
  return Math.min(99, Math.floor(written * 100 / expectedSize));
}

/** 链内增量进度呈报步进：written 跨 ≥5% expectedSize 才呈报一次（每 chunk 呈报不设）。 */
export const UPLOAD_PROGRESS_STEP_PERCENT = 5;

/**
 * 步进呈报判定单源：percent 距上次呈报 ≥ 步进值即呈报（host 可验）；100% 收尾
 * 呈报不经此闸（settleUpload 既有恒发）。首写即达步进（小文件百分比跳变）照报。
 */
export function progressStepReached(lastReportedPercent: number, percent: number): boolean {
  return percent - lastReportedPercent >= UPLOAD_PROGRESS_STEP_PERCENT;
}

export class InboundUploadStream {
  private staging: Staging;
  private expectedSize: number;
  private maxBytes: number;
  private expectedSha256: string | null;
  private chain: Promise<void>;
  private written: number = 0;
  private settled: boolean = false;
  private lastReportedPercent: number = 0;
  private onSettled: (result: UploadStreamResult) => void;
  private onProgress: ((written: number) => void) | null;

  /**
   * 可选尾参增量进度回调（缺省 null 存量构造零触碰）：串行链内 writeChunk
   * 落盘后按已写字节回调——feed 调用即轮询 bytesWritten 读陈旧值，必须链内；
   * 零定长不报增量；呈报频次为链内步进闸（跨 ≥5% expectedSize 恰一次，
   * progressStepReached 单源），UI 至少收 100% 与若干中间点，每 chunk 呈报不设。
   */
  constructor(env: StagingEnv, dir: string, fileName: string, expectedSha256: string | null,
    expectedSize: number, maxBytes: number, onSettled: (result: UploadStreamResult) => void,
    onProgress: ((written: number) => void) | null = null) {
    this.staging = new Staging(env);
    this.expectedSize = expectedSize;
    this.maxBytes = maxBytes;
    this.expectedSha256 = expectedSha256;
    this.onSettled = onSettled;
    this.onProgress = onProgress;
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
      // 空块跳过写盘/摘要（头区独占首包 leftover 长 0：喂空块触发摘要 md.update
      // 空数据 401＝真机/模拟器 upload 首块即 500 根因），但完成判定仍跑——零长
      // body（expectedSize=0）经空喂即收尾，非零长 body 空块仅 no-op 候后续实块
      if (chunk.length > 0) {
        if (this.written + chunk.length > this.expectedSize || this.written + chunk.length > this.maxBytes) {
          const oversize: UploadStreamResult = { outcome: 'oversize', staging: null, errorText: 'upload body 超出定长或总量上限' };
          this.settle(oversize);
          return;
        }
        await this.staging.writeChunk(chunk);
        this.written += chunk.length;
        if (this.onProgress !== null && this.expectedSize > 0) {
          const percent: number = uploadProgressPercent(this.written, this.expectedSize);
          if (progressStepReached(this.lastReportedPercent, percent)) {
            this.lastReportedPercent = percent;
            this.onProgress(this.written);
          }
        }
      }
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
