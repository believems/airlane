/**
 * LocalSend v2.2 prepare-upload 协议消息 DTO（字段集=ai-spec/protocol.md，
 * 零私有扩展）：请求 info+files、响应 sessionId+被接受文件 id→token 映射
 * （部分接收语义——只回接受的文件 token）。
 * 线形态：files 为 fileId 键控 JSON 映射（protocol.md「files 映射」，
 * macOS 母本 PrepareUploadRequestDto.files: [String: FileDto] 同形态）；
 * 内存 DTO 用 FileMetadata[]（id 内嵌），编解码函数承担数组↔映射转换。
 * sha256/preview/metadata 为 null 时字段不出 wire（官方可选字段形态）。
 */
import { DeviceInfo, deviceInfoFromJson } from '../discovery/DeviceInfo';

/**
 * 文件时间戳可选块（官方 LocalSend v2.2 规范钉值）：modified/accessed 均为
 * 可空 ISO 8601 日期时间字符串（如 "2021-01-01T12:34:56Z"），非数值时间戳。
 */
export interface FileMetadataTimes {
  modified: string | null;
  accessed: string | null;
}

export interface FileMetadata {
  id: string;
  fileName: string;
  size: number;
  fileType: string;
  sha256: string | null;
  preview: string | null;
  metadata: FileMetadataTimes | null;
}

export interface PrepareUploadRequest {
  info: DeviceInfo;
  files: FileMetadata[];
}

export interface PrepareUploadResponse {
  sessionId: string;
  files: Record<string, string>;
}

/**
 * 文件元数据构造：可选时间戳 metadata 缺 null（需要时调用方自行组装对象）。
 */
export function makeFileMetadata(id: string, fileName: string, size: number, fileType: string,
  sha256: string | null, preview: string | null): FileMetadata {
  const metadata: FileMetadata = {
    id: id,
    fileName: fileName,
    size: size,
    fileType: fileType,
    sha256: sha256,
    preview: preview,
    metadata: null
  };
  return metadata;
}

export function prepareUploadRequestToJson(req: PrepareUploadRequest): string {
  const filesRecord: Record<string, Object> = {};
  for (const file of req.files) {
    const entry: Record<string, Object> = {
      'id': file.id,
      'fileName': file.fileName,
      'size': file.size,
      'fileType': file.fileType
    };
    if (file.sha256 !== null) {
      entry['sha256'] = file.sha256;
    }
    if (file.preview !== null) {
      entry['preview'] = file.preview;
    }
    if (file.metadata !== null && (file.metadata.modified !== null || file.metadata.accessed !== null)) {
      // 可空时间戳字段 null 时不出 wire（与 sha256/preview 同口径）；
      // modified/accessed 全 null 时省略整个 metadata 键（不出 "metadata":{}）
      const times: Record<string, Object> = {};
      if (file.metadata.modified !== null) {
        times['modified'] = file.metadata.modified;
      }
      if (file.metadata.accessed !== null) {
        times['accessed'] = file.metadata.accessed;
      }
      entry['metadata'] = times;
    }
    filesRecord[file.id] = entry;
  }
  const root: Record<string, Object> = {
    'info': req.info,
    'files': filesRecord
  };
  return JSON.stringify(root);
}

/**
 * 容错解析：坏 JSON/缺 info/缺 files→null；files 逐项缺必需字段
 * （id/fileName/size/fileType）→null；sha256/preview/metadata 缺省 null
 * （metadata 在场时 modified/accessed 各自可空 ISO 8601 字符串，缺省 null）。
 */
export function parsePrepareUploadRequest(text: string): PrepareUploadRequest | null {
  try {
    const root: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
    const infoValue: Object = root['info'];
    const filesValue: Object = root['files'];
    if (infoValue === undefined || filesValue === undefined) {
      return null;
    }
    const info: DeviceInfo | null = deviceInfoFromJson(JSON.stringify(infoValue));
    if (info === null) {
      return null;
    }
    const filesRecord: Record<string, Object> = filesValue as Record<string, Object>;
    const files: FileMetadata[] = [];
    const keys: string[] = Object.keys(filesRecord);
    for (const key of keys) {
      const itemValue: Object = filesRecord[key];
      if (itemValue === undefined || itemValue === null) {
        return null;
      }
      const item: Record<string, Object> = itemValue as Record<string, Object>;
      const idValue: Object = item['id'];
      const fileNameValue: Object = item['fileName'];
      const sizeValue: Object = item['size'];
      const fileTypeValue: Object = item['fileType'];
      if (idValue === undefined || fileNameValue === undefined ||
        sizeValue === undefined || fileTypeValue === undefined) {
        return null;
      }
      const sha256Value: Object = item['sha256'];
      const previewValue: Object = item['preview'];
      const metadataValue: Object = item['metadata'];
      let times: FileMetadataTimes | null = null;
      if (metadataValue !== undefined && metadataValue !== null) {
        const timesRecord: Record<string, Object> = metadataValue as Record<string, Object>;
        const modifiedValue: Object = timesRecord['modified'];
        const accessedValue: Object = timesRecord['accessed'];
        // modified/accessed 各自可空（官方 ISO 8601 字符串），缺省 null 保留可选块
        const modified: string | null =
          modifiedValue === undefined || modifiedValue === null ? null : modifiedValue as string;
        const accessed: string | null =
          accessedValue === undefined || accessedValue === null ? null : accessedValue as string;
        times = { modified: modified, accessed: accessed };
      }
      const file: FileMetadata = {
        id: idValue as string,
        fileName: fileNameValue as string,
        size: sizeValue as number,
        fileType: fileTypeValue as string,
        sha256: sha256Value === undefined || sha256Value === null ? null : sha256Value as string,
        preview: previewValue === undefined || previewValue === null ? null : previewValue as string,
        metadata: times
      };
      files.push(file);
    }
    const request: PrepareUploadRequest = { info: info, files: files };
    return request;
  } catch (err) {
    return null;
  }
}

export function prepareUploadResponseToJson(resp: PrepareUploadResponse): string {
  return JSON.stringify(resp);
}

/**
 * 容错解析：坏 JSON/缺 sessionId/缺 files→null；files 空对象合法
 * （解析容错边界——403 全拒不走此路径）。
 */
export function parsePrepareUploadResponse(text: string): PrepareUploadResponse | null {
  try {
    const root: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
    const sessionIdValue: Object = root['sessionId'];
    const filesValue: Object = root['files'];
    if (sessionIdValue === undefined || filesValue === undefined) {
      return null;
    }
    const filesRecord: Record<string, string> = filesValue as Record<string, string>;
    const files: Record<string, string> = {};
    const keys: string[] = Object.keys(filesRecord);
    for (const key of keys) {
      files[key] = filesRecord[key];
    }
    const response: PrepareUploadResponse = { sessionId: sessionIdValue as string, files: files };
    return response;
  } catch (err) {
    return null;
  }
}

/**
 * UUID v4 token：8-4-4-4-12 十六进制，第 13 hex 位固定 '4'（版本），
 * 第 17 hex 位 variant [89ab]。随机源参数化（host 单测注入确定性假源，
 * 设备侧默认 Math.random）——token 安全语义由双向证书 TLS 通道+会话绑定
 * 承担，非密码学随机可接受（口径显式钉死不静默）。
 */
export function generateToken(randomSource: () => number = Math.random): string {
  const hexDigits: string = '0123456789abcdef';
  const chars: string[] = [];
  for (let i = 0; i < 32; i++) {
    let nibble: number = Math.floor(randomSource() * 16);
    if (nibble < 0 || nibble > 15) {
      nibble = 0;
    }
    chars.push(hexDigits.charAt(nibble));
  }
  chars[12] = '4';
  let variant: number = Math.floor(randomSource() * 4);
  if (variant < 0 || variant > 3) {
    variant = 0;
  }
  chars[16] = hexDigits.charAt(8 + variant);
  return chars.slice(0, 8).join('') + '-' + chars.slice(8, 12).join('') + '-' +
    chars.slice(12, 16).join('') + '-' + chars.slice(16, 20).join('') + '-' +
    chars.slice(20, 32).join('');
}

/**
 * 响应 token 子集提取（R2 部分接收）：发送侧只对有 token 的文件发起 upload。
 */
export function acceptedFileIds(response: PrepareUploadResponse): string[] {
  return Object.keys(response.files);
}