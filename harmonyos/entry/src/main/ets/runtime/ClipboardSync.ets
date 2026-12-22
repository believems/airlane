/**
 * 剪贴板收向写回编排与设备接口面（B 稿 §8.4+D1 甲/P1，host 单测直测）：
 * 写回四门槛（整会话单文件+判定集命中+发送方指纹===配对目标+类型开关）全过
 * 才写回；文本读落盘内容以本体为去重键、图片以 saved sha256Hex 为键免读内容；
 * 写回开始即记抑制门（门包写，自身写回触发的迟到 update 回调被抑制窗吞掉）；
 * 同内容键 3 秒内不二次写回（回环防）。发向=用户可见「粘贴导入」交互面
 * （readTextByUser/importImageToPngFile），不做静默后台读；设备读写实现归
 * netstack/ClipboardPort（64MB 预检在实现侧：文本 UTF-8 字节/图片像素字节）。
 * 事件 payload 零内容零键值（仅类型），port null/异常容错不炸接收链。
 */
import { IncomingRequest, SavedFileSummary } from '../policy/IncomingTransferHandler';
import { FileMetadata } from '../core/transfer/ProtocolMessages';
import { isClipboardTextPayload, isClipboardImagePayload } from './ClipboardRules';
import { ClipboardDedupGate } from './ClipboardGate';
import { SettingsSnapshot } from './Snapshot';

/** 文本粘贴导入结果（byteLength=UTF-8 字节数；超限/空载荷 ok=false 拒导）。 */
export interface ClipboardTextImport {
  ok: boolean;
  text: string;
  byteLength: number;
  rejectReason: string;
}

/** 图片粘贴导入结果（path=PNG 临时文件沙箱路径——发向出站 readFileChunk 数据源）。 */
export interface ClipboardImageImport {
  ok: boolean;
  path: string;
  size: number;
  width: number;
  height: number;
  rejectReason: string;
}

/**
 * 剪贴板设备接口（定义在 runtime，netstack/ClipboardPort 实现）：读取仅经
 * 用户可见粘贴导入交互（D1 甲）；写回=收向自动（抑制门由 Coordinator 包调用，
 * 设备件不做抑制簿记）。
 */
export interface ClipboardFace {
  readTextByUser(): Promise<ClipboardTextImport>;
  importImageToPngFile(dir: string): Promise<ClipboardImageImport>;
  writeText(text: string): Promise<void>;
  writeImageFile(path: string): Promise<void>;
}

/** 写回计划（kind 类型/path 落盘终路径/contentKey 去重键/previewText 预览）。 */
export interface ClipboardWritebackPlan {
  kind: 'text' | 'image';
  path: string;
  contentKey: string;
  previewText: string;
}

/**
 * 写回四门槛判定（全过才非 null）：①整会话单文件（files.length===1 且
 * saved.length===1）；②判定集命中（text→isClipboardTextPayload/image→
 * isClipboardImagePayload，fileType 字段承载 MIME 值）；③发送方指纹===
 * settings.clipboardTarget 配对对端（P1——'' 目标=不写回，收到的剪贴板负载
 * 按普通文件落盘）；④类型开关（text→clipboardTextSync/image→clipboardImageSync）。
 * contentKey：text=文件内容（读侧填）/image=saved[0].sha256Hex；previewText：
 * text 取内容（读侧填）/image 空。
 */
export function clipboardWritebackPlan(request: IncomingRequest, saved: SavedFileSummary[],
  settings: SettingsSnapshot): ClipboardWritebackPlan | null {
  if (request.files.length !== 1 || saved.length !== 1) {
    return null;
  }
  const target: string = settings.clipboardTarget ?? '';
  if (target === '' || request.sender.fingerprint !== target) {
    return null;
  }
  const meta: FileMetadata = request.files[0];
  if ((settings.clipboardTextSync ?? true) &&
    isClipboardTextPayload(meta.fileName, meta.fileType, meta.size)) {
    const textPlan: ClipboardWritebackPlan = {
      kind: 'text', path: saved[0].finalPath, contentKey: '', previewText: ''
    };
    return textPlan;
  }
  if ((settings.clipboardImageSync ?? true) &&
    isClipboardImagePayload(meta.fileName, meta.fileType, meta.size)) {
    const imagePlan: ClipboardWritebackPlan = {
      kind: 'image', path: saved[0].finalPath, contentKey: saved[0].sha256Hex, previewText: ''
    };
    return imagePlan;
  }
  return null;
}

/** 写回结果（written 是否执行写回/kind 负载类型；未写回时 kind 仅占位无消费语义）。 */
export interface ClipboardWritebackOutcome {
  written: boolean;
  kind: 'text' | 'image';
}

/**
 * 收向写回编排：plan 判定→内容键查重（3 秒去重窗）→写回开始即记门
 * （recordWrite 包写：抑制窗+内容键窗）→port 写回→成功 emit
 * clipboard:written:text|image（零内容零键值）。时刻经 gate 注入时钟取值
 * （传 NaN 回落注入时钟）。port null/读写异常→{written:false} 容错不炸接收链。
 */
export class ClipboardSyncCoordinator {
  private port: ClipboardFace | null;
  private gate: ClipboardDedupGate;
  private readTextFile: (path: string) => Promise<string>;

  constructor(port: ClipboardFace | null, gate: ClipboardDedupGate,
    readTextFile: (path: string) => Promise<string>) {
    this.port = port;
    this.gate = gate;
    this.readTextFile = readTextFile;
  }

  async handleIncoming(request: IncomingRequest, saved: SavedFileSummary[], settings: SettingsSnapshot,
    onEngineEvent: (payload: string) => void): Promise<ClipboardWritebackOutcome> {
    const plan: ClipboardWritebackPlan | null = clipboardWritebackPlan(request, saved, settings);
    if (plan === null) {
      const skipped: ClipboardWritebackOutcome = { written: false, kind: 'text' };
      return skipped;
    }
    const port: ClipboardFace | null = this.port;
    if (port === null) {
      const unavailable: ClipboardWritebackOutcome = { written: false, kind: plan.kind };
      return unavailable;
    }
    try {
      if (plan.kind === 'text') {
        return await this.writeTextPayload(port, plan, onEngineEvent);
      }
      return await this.writeImagePayload(port, plan, onEngineEvent);
    } catch (err) {
      // 写回链路异常静默容错——接收终态收尾不受影响
      const failed: ClipboardWritebackOutcome = { written: false, kind: plan.kind };
      return failed;
    }
  }

  /** 文本写回：读落盘内容→本体为键查重→门包写→事件零内容。 */
  private async writeTextPayload(port: ClipboardFace, plan: ClipboardWritebackPlan,
    onEngineEvent: (payload: string) => void): Promise<ClipboardWritebackOutcome> {
    const content: string = await this.readTextFile(plan.path);
    plan.contentKey = content;
    plan.previewText = content;
    if (this.gate.duplicateOfRecentWrite(content, Number.NaN)) {
      const duplicate: ClipboardWritebackOutcome = { written: false, kind: 'text' };
      return duplicate;
    }
    this.gate.recordWrite(content, Number.NaN);
    await port.writeText(content);
    onEngineEvent('clipboard:written:text');
    const written: ClipboardWritebackOutcome = { written: true, kind: 'text' };
    return written;
  }

  /** 图片写回：sha256Hex 为键免读内容→查重→门包写（writeImageFile 收路径）。 */
  private async writeImagePayload(port: ClipboardFace, plan: ClipboardWritebackPlan,
    onEngineEvent: (payload: string) => void): Promise<ClipboardWritebackOutcome> {
    if (this.gate.duplicateOfRecentWrite(plan.contentKey, Number.NaN)) {
      const duplicate: ClipboardWritebackOutcome = { written: false, kind: 'image' };
      return duplicate;
    }
    this.gate.recordWrite(plan.contentKey, Number.NaN);
    await port.writeImageFile(plan.path);
    onEngineEvent('clipboard:written:image');
    const written: ClipboardWritebackOutcome = { written: true, kind: 'image' };
    return written;
  }
}
