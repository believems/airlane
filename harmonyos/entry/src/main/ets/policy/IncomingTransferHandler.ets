/**
 * 接收策略注入面（B 稿 §2 policy 层粒度）：authorize（门卫+PIN+指纹
 * 三判定合成）/stagingPath/progress/completed/failed/cancelled 六方法。
 * 纯接口定义零逻辑——实现方=阶段 3 UI 装配；ACCEPT_PARTIAL+acceptedFiles
 * 子集表达部分接收语义（protocol.md：只回接受的文件 token）。
 */
import { DeviceInfo } from '../core/discovery/DeviceInfo';
import { FileMetadata } from '../core/transfer/ProtocolMessages';

export interface IncomingRequest {
  sender: DeviceInfo;
  remoteAddress: string;
  files: FileMetadata[];
  submittedPin: string | null;
}

export enum AuthorizationDecision {
  REJECT,
  AWAIT_DECISION,
  ACCEPT,
  ACCEPT_PARTIAL
}

export interface AcceptedFile {
  fileId: string;
  token: string;
}

export interface AuthorizationResult {
  decision: AuthorizationDecision;
  acceptedFiles: AcceptedFile[];
}

export interface SavedFileSummary {
  fileId: string;
  fileName: string;
  finalPath: string;
  size: number;
  sha256Hex: string;
}

export interface IncomingTransferHandler {
  authorize(request: IncomingRequest): AuthorizationResult;
  stagingPath(request: IncomingRequest, fileId: string): string;
  onProgress(sessionId: string, fileId: string, progressPercent: number): void;
  onCompleted(sessionId: string, saved: SavedFileSummary[]): void;
  onFailed(sessionId: string, reason: string): void;
  onCancelled(sessionId: string): void;
}