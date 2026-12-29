/**
 * 入站 upload 流式落盘编排（core 逻辑层，零设备 API 直依）：逐块喂入
 * Staging.writeChunk（增量摘要复用），按定长完成收尾，超定长/超总量上限拒收
 * 并清理 .part；settlement 经注入回调呈报（completed/oversize/error）；
 * 增量进度经可选链内回调呈报已写字节（百分比换算单源 uploadProgressPercent，
 * 呈报频次为 ≥5% 步进闸 progressStepReached——每 chunk 呈报不设）。
 * feed 链停摆检测锚 lastActivityAtMs（链内写盘推进刷新）：netstack 尾损竞态
 * 形态下收包派发停、written 冻结于定长前——锚冻结 ≥UPLOAD_STALL_FAIL_FAST_MS
 * 即停摆（读死写活），服务器侧写回 5xx fail-fast 消费（HttpServerSubset）。
 * 文件系统/摘要经 StagingEnv 注入——host 内存假实现可验，设备真实现
 * netstack/DeviceStagingEnv 同构。真 fs/大文件运行回归挂真机。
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
 * upload 停摆快速失败阈值：链内最后推进后 15s 无进展即停摆确诊（读死写活
 * 形态——收包 message 派发停、conn.send 写回仍活）。15s 阈值＝快速层，
 * 300s 空闲回收（INBOUND_SESSION_IDLE_TIMEOUT_SECS）保留保底层。
 */
export const UPLOAD_STALL_FAIL_FAST_MS = 15000;

/**
 * 停摆判定单源：链内最后活动距今 ≥15s 即停摆（host 可验）。锚为 feed 链
 * 写盘推进刷新的 lastActivityAtMs——慢速传输链内持续推进即刷新不触发
 * （不误杀慢传）；仅收包停＋written 冻结于定长前才触发（服务器侧
 * uploadStallFailFastDue 复合守卫消费）。
 */
export function uploadFeedStalled(lastActivityAtMs: number, nowMs: number): boolean {
  return nowMs - lastActivityAtMs >= UPLOAD_STALL_FAIL_FAST_MS;
}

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
  /** feed 链最后活动时刻（构造即起点，链内写盘推进刷新）：停摆检测锚。 */
  private lastActivityAtMs: number = Date.now();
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
        // 链内推进即活动：写盘完成刷新停摆锚（慢盘逐块仍在推进＝活，不误杀；
        // 空块跳写不刷新＝无进展不计活动）
        this.lastActivityAtMs = Date.now();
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

  /** 申报定长（CL 头区值/chunked 元数据 size）：停摆检测收尾窗判定（written
   * 已达定长＝fsync/摘要收尾窗，非停摆）消费。 */
  expectedBytes(): number {
    return this.expectedSize;
  }

  /** feed 链最后活动时刻（停摆检测锚，uploadFeedStalled 消费）。 */
  lastActivityAt(): number {
    return this.lastActivityAtMs;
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
