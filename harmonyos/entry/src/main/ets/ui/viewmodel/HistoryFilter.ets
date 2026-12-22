/**
 * S02 历史过滤判定纯函数（无 ArkUI 装饰器，host 可测）：方向+搜索词+时间窗+
 * 类型 chips 组合交集判定单源。搜索词大小写不敏感子串（文件名或对端名）；
 * 时间窗按 finishedAtMs（today=当日 0 点起/week=近 7 天/all 恒真，nowMs 注入）；
 * 类型按 fileName 扩展名映射单源（历史记录无 fileType 字段，扩展名表为唯一
 * 判定源，无字段兜底双源）：clipboard 以 `clipboard.` 文件名前缀命中。
 */
import { HistoryEntryRecord } from '../../core/history/HistoryPrune';

/** 过滤条件态（方向分段+搜索词+时间 chips+类型 chips 四维）。 */
export interface HistoryFilter {
  direction: 'incoming' | 'outgoing';
  query: string;
  timeWindow: 'all' | 'today' | 'week';
  fileType: 'all' | 'image' | 'video' | 'document' | 'archive' | 'clipboard';
}

const WEEK_MS: number = 7 * 86400000;

/** 类型 chips 扩展名映射表（Minor2 单源：小写扩展名→类型域）。 */
const EXTENSION_TYPES: Map<string, string> = new Map<string, string>([
  ['png', 'image'], ['jpg', 'image'], ['jpeg', 'image'], ['gif', 'image'], ['webp', 'image'], ['heic', 'image'],
  ['mp4', 'video'], ['mov', 'video'], ['avi', 'video'], ['mkv', 'video'],
  ['pdf', 'document'], ['doc', 'document'], ['docx', 'document'], ['txt', 'document'],
  ['md', 'document'], ['xls', 'document'], ['xlsx', 'document'], ['ppt', 'document'],
  ['zip', 'archive'], ['rar', 'archive'], ['7z', 'archive'], ['tar', 'archive'], ['gz', 'archive']
]);

/** 当日 0 点（本地时区，today 窗边界）。 */
function dayStartOf(nowMs: number): number {
  const date: Date = new Date(nowMs);
  date.setHours(0, 0, 0, 0);
  return date.getTime();
}

/** fileName 扩展名类型域（无扩展/未匹配扩展→''，具体 chips 全不中）。 */
function extensionType(fileName: string): string {
  const dot: number = fileName.lastIndexOf('.');
  if (dot < 0 || dot === fileName.length - 1) {
    return '';
  }
  const ext: string = fileName.substring(dot + 1).toLowerCase();
  const mapped: string | undefined = EXTENSION_TYPES.get(ext);
  return mapped === undefined ? '' : mapped;
}

function matchesTimeWindow(finishedAtMs: number, timeWindow: 'all' | 'today' | 'week', nowMs: number): boolean {
  if (timeWindow === 'today') {
    return finishedAtMs >= dayStartOf(nowMs);
  }
  if (timeWindow === 'week') {
    return finishedAtMs >= nowMs - WEEK_MS;
  }
  return true;
}

function matchesFileType(fileName: string, fileType: 'all' | 'image' | 'video' | 'document' | 'archive' | 'clipboard'): boolean {
  if (fileType === 'all') {
    return true;
  }
  if (fileType === 'clipboard') {
    return fileName.toLowerCase().startsWith('clipboard.');
  }
  return extensionType(fileName) === fileType;
}

/** 组合交集判定：方向+搜索+时间窗+类型四条件全过才真。 */
export function matchesHistoryFilter(record: HistoryEntryRecord, filter: HistoryFilter, nowMs: number): boolean {
  if (record.direction !== filter.direction) {
    return false;
  }
  const query: string = filter.query.trim().toLowerCase();
  if (query !== '' && record.fileName.toLowerCase().indexOf(query) < 0 &&
    record.peerAlias.toLowerCase().indexOf(query) < 0) {
    return false;
  }
  if (!matchesTimeWindow(record.finishedAtMs, filter.timeWindow, nowMs)) {
    return false;
  }
  return matchesFileType(record.fileName, filter.fileType);
}