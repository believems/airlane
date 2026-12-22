/**
 * S04 发送·内容选择 ViewModel：目标集/内容面板（文件/文本/剪贴板三分支）/
 * fileId→URI 映射构造。判定逻辑落本文件纯函数（host 可验）；装饰类仅持
 * @Trace UI 状态。文本面板以 clipboard.txt 单文件 text/plain 包装（B 稿 §8.4
 * 发送侧约定）；文件面板经 DocumentViewPicker 多选 URI→fs.stat 取 size+文件名
 * →FileMetadata；剪贴板面板=用户可见「粘贴导入」（D1 甲，dispatch 动作面消费，
 * 文本 preview 填本体/图片不填——B 稿 §8.4）。
 * PIN 不在发送前预判（D8）：弹窗统一由 401 流触发（出站编排 pinPrompt 链）。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { AppDispatch } from './AppDispatch';
import { PeerView } from '../../runtime/Snapshot';
import { FileMetadata, makeFileMetadata, generateToken } from '../../core/transfer/ProtocolMessages';
import { OutboundSpec } from '../../core/transfer/OutboundQueue';
import { PinPromptPolicy } from '../../core/session/RetrySpec';
import { encodeUtf8 } from '../../core/Text';
import { ClipboardTextImport, ClipboardImageImport } from '../../runtime/ClipboardSync';
import { BatchNavParam, BatchSessionSeed } from './NavParams';

/** 文件面板条目（勾选态+数据源 URI，fileId 为出站 readFileChunk 映射键）。 */
export interface ComposeFileItem {
  fileId: string;
  fileName: string;
  size: number;
  uri: string;
  checked: boolean;
}

/** 发送载荷构造结果：协议元数据+数据源映射+总字节（速度计算/摘要数据源）。 */
export interface ComposePayload {
  files: FileMetadata[];
  fileSources: Record<string, string>;
  totalBytes: number;
}

/**
 * 扩展名→MIME 映射单源（文件面板元数据 fileType 构造）：未识别回落
 * application/octet-stream。与历史类型 chips 判定（任务 14）分置——此处为
 * 发送侧协议 fileType，彼处为历史过滤分类，语义不同不设第二映射源。
 */
export function mimeFromFileName(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  const ext: string = dot >= 0 ? fileName.substring(dot + 1).toLowerCase() : '';
  if (ext === 'png') {
    return 'image/png';
  }
  if (ext === 'jpg' || ext === 'jpeg') {
    return 'image/jpeg';
  }
  if (ext === 'gif') {
    return 'image/gif';
  }
  if (ext === 'webp') {
    return 'image/webp';
  }
  if (ext === 'heic') {
    return 'image/heic';
  }
  if (ext === 'mp4') {
    return 'video/mp4';
  }
  if (ext === 'mov') {
    return 'video/quicktime';
  }
  if (ext === 'avi') {
    return 'video/x-msvideo';
  }
  if (ext === 'mkv') {
    return 'video/x-matroska';
  }
  if (ext === 'txt' || ext === 'md') {
    return 'text/plain';
  }
  if (ext === 'csv') {
    return 'text/csv';
  }
  if (ext === 'pdf') {
    return 'application/pdf';
  }
  if (ext === 'zip') {
    return 'application/zip';
  }
  if (ext === 'rar') {
    return 'application/x-rar-compressed';
  }
  if (ext === '7z') {
    return 'application/x-7z-compressed';
  }
  if (ext === 'tar') {
    return 'application/x-tar';
  }
  if (ext === 'gz') {
    return 'application/gzip';
  }
  if (ext === 'doc' || ext === 'docx') {
    return 'application/msword';
  }
  if (ext === 'xls' || ext === 'xlsx') {
    return 'application/vnd.ms-excel';
  }
  if (ext === 'ppt' || ext === 'pptx') {
    return 'application/vnd.ms-powerpoint';
  }
  if (ext === 'mp3') {
    return 'audio/mpeg';
  }
  return 'application/octet-stream';
}

/**
 * 发送使能判定单源：目标非空且内容非空（文件=勾选数>0／文本=非空串／
 * 剪贴板=已导入）。clipboardImported 可选参默认 false——既有两分支调用零改动。
 */
export function composeCanSend(targetCount: number, panel: string, checkedCount: number, textLength: number,
  clipboardImported: boolean = false): boolean {
  if (targetCount === 0) {
    return false;
  }
  if (panel === 'file') {
    return checkedCount > 0;
  }
  if (panel === 'clipboard') {
    return clipboardImported;
  }
  return textLength > 0;
}

/**
 * 剪贴板文本负载构造（纯计算 host 可验）：单文件 clipboard.txt/text/plain，
 * size=导入 UTF-8 字节长，preview=文本本体（B 稿 §8.4 文本单文件填 preview）；
 * fileSources 指向沙箱临时文件路径（出站 readFileChunk 数据源）。
 */
export function clipboardTextPayload(imported: ClipboardTextImport, fileId: string, path: string): ComposePayload {
  const sources: Record<string, string> = {};
  sources[fileId] = path;
  const files: FileMetadata[] = [makeFileMetadata(fileId, 'clipboard.txt', imported.byteLength, 'text/plain', null, imported.text)];
  const payload: ComposePayload = { files: files, fileSources: sources, totalBytes: imported.byteLength };
  return payload;
}

/**
 * 剪贴板图片负载构造（纯计算 host 可验）：单文件 clipboard.png/image/png，
 * size=PNG 落盘字节长，preview 不填（B 稿 §8.4 图片不填 preview）；
 * fileSources 指向导入所得 PNG 沙箱路径。
 */
export function clipboardImagePayload(imported: ClipboardImageImport, fileId: string): ComposePayload {
  const sources: Record<string, string> = {};
  sources[fileId] = imported.path;
  const files: FileMetadata[] = [makeFileMetadata(fileId, 'clipboard.png', imported.size, 'image/png', null, null)];
  const payload: ComposePayload = { files: files, fileSources: sources, totalBytes: imported.size };
  return payload;
}

/**
 * 剪贴板面板预览注入载荷（开发验证面专用——种子值与注入入口仅存自检台域，
 * 产品路径恒 null；可选参消费侧兜底，存量构造零改动）。
 */
export interface ComposeClipboardSeed {
  text: ClipboardTextImport | null;
  image: ClipboardImageImport | null;
}

/** URI 末段取文件名（解码百分号转义）。 */
export function fileNameFromUri(uri: string): string {
  const segments: string[] = uri.split('/');
  const last: string = segments.length > 0 ? segments[segments.length - 1] : '';
  try {
    return decodeURIComponent(last);
  } catch (err) {
    return last;
  }
}

@ObservedV2
export class ComposeViewModel {
  @Trace targets: string[] = [];
  @Trace panel: string = 'file';
  @Trace items: ComposeFileItem[] = [];
  @Trace text: string = '';
  /** 剪贴板文本导入态（null=未导入；与图片导入态互斥——单文件负载）。 */
  @Trace importedText: ClipboardTextImport | null = null;
  /** 剪贴板图片导入态（null=未导入；path=PNG 沙箱临时文件）。 */
  @Trace importedImage: ClipboardImageImport | null = null;

  setTargets(fingerprints: string[]): void {
    this.targets = fingerprints.slice();
  }

  addTargets(fingerprints: string[]): void {
    const next: string[] = this.targets.slice();
    for (const fp of fingerprints) {
      if (next.indexOf(fp) < 0) {
        next.push(fp);
      }
    }
    this.targets = next;
  }

  removeTarget(fingerprint: string): void {
    this.targets = this.targets.filter((fp: string): boolean => fp !== fingerprint);
  }

  /** DocumentViewPicker 多选 URI 清单→stat 取 size+文件名→条目（默认勾选）。 */
  addFilesFromUris(uris: string[]): void {
    const next: ComposeFileItem[] = this.items.slice();
    for (const uri of uris) {
      let size: number = 0;
      try {
        size = fs.statSync(uri).size;
      } catch (err) {
        size = 0;
      }
      const item: ComposeFileItem = {
        fileId: generateToken(),
        fileName: fileNameFromUri(uri),
        size: size,
        uri: uri,
        checked: true
      };
      next.push(item);
    }
    this.items = next;
  }

  toggleItem(fileId: string): void {
    this.items = this.items.map((item: ComposeFileItem): ComposeFileItem => {
      if (item.fileId !== fileId) {
        return item;
      }
      const toggled: ComposeFileItem = {
        fileId: item.fileId,
        fileName: item.fileName,
        size: item.size,
        uri: item.uri,
        checked: !item.checked
      };
      return toggled;
    });
  }

  checkedCount(): number {
    let count: number = 0;
    for (const item of this.items) {
      if (item.checked) {
        count += 1;
      }
    }
    return count;
  }

  checkedBytes(): number {
    let total: number = 0;
    for (const item of this.items) {
      if (item.checked) {
        total += item.size;
      }
    }
    return total;
  }

  /** 剪贴板已导入判定（发送使能/摘要第三形态数据源）。 */
  clipboardImported(): boolean {
    return this.importedText !== null || this.importedImage !== null;
  }

  /**
   * 粘贴导入（D1 甲用户可见交互——按钮触发，不做静默后台读）：dispatch 动作面
   * 消费（文本 readTextByUser/图片 importImageToPngFile(cacheDir)，64MB 预检在
   * 设备件实现侧）。成功→置对应导入态并清另一类型（单文件负载互斥）；失败→
   * 导入态不动，返回 rejectReason 供页面 Toast 如实呈现（''=成功）。
   */
  async importClipboard(kind: 'text' | 'image', dispatch: AppDispatch, cacheDir: string): Promise<string> {
    if (kind === 'text') {
      const result: ClipboardTextImport = await dispatch.importClipboardText();
      if (!result.ok) {
        return result.rejectReason;
      }
      this.importedText = result;
      this.importedImage = null;
      return '';
    }
    const result: ClipboardImageImport = await dispatch.importClipboardImage(cacheDir);
    if (!result.ok) {
      return result.rejectReason;
    }
    this.importedImage = result;
    this.importedText = null;
    return '';
  }

  /**
   * 剪贴板发送载荷构造：文本=fs 写 UTF-8 临时文件 ${cacheDir}/clipboard.txt
   * （既有文本包装同构）+纯函数构造（preview 填本体）；图片=导入所得 PNG path
   * 直接作数据源（preview 不填）。未导入→null（发送使能门已拦，兜底空载荷）。
   */
  clipboardPayload(cacheDir: string): ComposePayload | null {
    if (this.importedText !== null) {
      const path: string = `${cacheDir}/clipboard.txt`;
      const file: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, this.importedText.text);
      fs.closeSync(file);
      return clipboardTextPayload(this.importedText, generateToken(), path);
    }
    if (this.importedImage !== null) {
      return clipboardImagePayload(this.importedImage, generateToken());
    }
    return null;
  }

  /**
   * 发送载荷构造：文件面板=勾选条目→FileMetadata+fileId→URI 映射；文本面板=
   * clipboard.txt 单文件 text/plain（沙箱落盘供出站 readFileChunk，preview 携文本）；
   * 剪贴板面板=clipboardPayload（cacheDir 临时文件/导入 PNG 数据源）。
   */
  buildPayload(filesDir: string, cacheDir: string = ''): ComposePayload {
    const sources: Record<string, string> = {};
    if (this.panel === 'clipboard') {
      const payload: ComposePayload | null = this.clipboardPayload(cacheDir);
      if (payload !== null) {
        return payload;
      }
      const empty: ComposePayload = { files: [], fileSources: sources, totalBytes: 0 };
      return empty;
    }
    if (this.panel === 'file') {
      const files: FileMetadata[] = [];
      let total: number = 0;
      for (const item of this.items) {
        if (!item.checked) {
          continue;
        }
        files.push(makeFileMetadata(item.fileId, item.fileName, item.size,
          mimeFromFileName(item.fileName), null, null));
        sources[item.fileId] = item.uri;
        total += item.size;
      }
      const payload: ComposePayload = { files: files, fileSources: sources, totalBytes: total };
      return payload;
    }
    const textBytes: Uint8Array = encodeUtf8(this.text);
    const path: string = `${filesDir}/clipboard.txt`;
    const file: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, this.text);
    fs.closeSync(file);
    const fileId: string = generateToken();
    sources[fileId] = path;
    const files: FileMetadata[] = [makeFileMetadata(fileId, 'clipboard.txt', textBytes.length, 'text/plain', null, this.text)];
    const payload: ComposePayload = { files: files, fileSources: sources, totalBytes: textBytes.length };
    return payload;
  }

  /**
   * 发送动作：逐目标构造 OutboundSpec（单台 PROMPT／群发 FAIL_FAST），经
   * dispatch.sendOutbound/sendBatch 入队，返回批次页导航参数（会话种子+总字节+
   * 发起时刻）。目标身份从 peers 解析；解析不到的目标跳过。
   */
  send(dispatch: AppDispatch, peers: PeerView[], filesDir: string, cacheDir: string = ''): BatchNavParam | null {
    const payload: ComposePayload = this.buildPayload(filesDir, cacheDir);
    if (payload.files.length === 0) {
      return null;
    }
    const specs: OutboundSpec[] = [];
    const seeds: BatchSessionSeed[] = [];
    const policy: PinPromptPolicy = this.targets.length > 1 ? PinPromptPolicy.FAIL_FAST : PinPromptPolicy.PROMPT;
    for (const fp of this.targets) {
      let peer: PeerView | null = null;
      for (const candidate of peers) {
        if (candidate.fingerprint === fp) {
          peer = candidate;
          break;
        }
      }
      if (peer === null) {
        continue;
      }
      const target: PeerView = peer;
      const spec: OutboundSpec = {
        targetFingerprint: target.fingerprint,
        targetAlias: target.noteAlias !== null && target.noteAlias !== '' ? target.noteAlias : target.alias,
        targetAddress: target.address,
        targetPort: target.port,
        files: payload.files,
        pinPromptPolicy: policy
      };
      specs.push(spec);
      seeds.push({ sessionId: '', fingerprint: target.fingerprint, alias: spec.targetAlias });
    }
    if (specs.length === 0) {
      return null;
    }
    const startedAtMs: number = Date.now();
    let ids: string[];
    if (specs.length === 1) {
      ids = [dispatch.sendOutbound(specs[0], payload.fileSources)];
    } else {
      ids = dispatch.sendBatch(specs, payload.fileSources);
    }
    for (let i = 0; i < seeds.length && i < ids.length; i++) {
      seeds[i].sessionId = ids[i];
    }
    const param: BatchNavParam = { sessions: seeds, totalBytes: payload.totalBytes, startedAtMs: startedAtMs };
    return param;
  }
}
