/**
 * 剪贴板负载判定纯函数（对齐双端会话约定，B 稿 §8.4，host 单测直测）：
 * 文本=clipboard.txt 或 10-13 位纯数字名.txt + text/plain；
 * 图片=四形态命名（clipboard.png / clipboard-image.<ext> /
 * Mac_Clipboard_<数字>.png / clipboard_ 前缀）+ mime 与扩展名匹配；
 * 一律 ≤64MB、大小写不敏感。判定仅接受单文件元数据形态——整会话单文件
 * 门槛（files.length===1）由收向写回编排 clipboardWritebackPlan 消费。
 * globMatch 供截图排除规则整名匹配（零规则全发/单条 '*' 事实关停）。
 */

export const CLIPBOARD_MAX_BYTES = 67108864;

const TEXT_MIME = 'text/plain';
const TIMESTAMP_NAME_PATTERN = /^[0-9]{10,13}\.txt$/;
const MAC_CLIPBOARD_PATTERN = /^mac_clipboard_[0-9]+\.png$/;
const CLIPBOARD_PREFIX_PATTERN = /^clipboard_.+\.(png|jpg|jpeg|gif|bmp)$/;
const GLOB_ESCAPE_CHARS = '\\^$.|+()[]{}';

/**
 * 图片扩展名 → mime 映射（jpg/jpeg 同归 image/jpeg）。
 */
function imageMimeForExt(ext: string): string {
  if (ext === 'png') {
    return 'image/png';
  }
  if (ext === 'jpg' || ext === 'jpeg') {
    return 'image/jpeg';
  }
  if (ext === 'gif') {
    return 'image/gif';
  }
  if (ext === 'bmp') {
    return 'image/bmp';
  }
  return '';
}

function sizeWithinLimit(size: number): boolean {
  return Number.isFinite(size) && size >= 0 && size <= CLIPBOARD_MAX_BYTES;
}

/**
 * 文本负载判定：mime=text/plain + 文件名 clipboard.txt 或
 * 10-13 位纯数字名.txt（会话时间戳形态）+ ≤64MB，大小写不敏感。
 * 空剪贴板载荷天然 false 兜底（拒收不进史）。
 */
export function isClipboardTextPayload(fileName: string, mime: string, size: number): boolean {
  if (mime.toLowerCase() !== TEXT_MIME || !sizeWithinLimit(size)) {
    return false;
  }
  const name: string = fileName.toLowerCase();
  return name === 'clipboard.txt' || TIMESTAMP_NAME_PATTERN.test(name);
}

/**
 * 图片负载判定（四形态，大小写不敏感，mime 须与扩展名匹配，≤64MB）：
 * ① clipboard.png；② clipboard-image.<png|jpg|bmp|gif>；
 * ③ Mac_Clipboard_<数字>.png；④ clipboard_ 前缀 + <png|jpg|jpeg|gif|bmp>。
 */
export function isClipboardImagePayload(fileName: string, mime: string, size: number): boolean {
  if (!sizeWithinLimit(size)) {
    return false;
  }
  const name: string = fileName.toLowerCase();
  const loweredMime: string = mime.toLowerCase();
  if (name === 'clipboard.png') {
    return loweredMime === 'image/png';
  }
  if (name === 'clipboard-image.png' || name === 'clipboard-image.jpg' ||
    name === 'clipboard-image.bmp' || name === 'clipboard-image.gif') {
    const ext: string = name.substring(name.lastIndexOf('.') + 1);
    return loweredMime === imageMimeForExt(ext);
  }
  if (MAC_CLIPBOARD_PATTERN.test(name)) {
    return loweredMime === 'image/png';
  }
  if (CLIPBOARD_PREFIX_PATTERN.test(name)) {
    const ext: string = name.substring(name.lastIndexOf('.') + 1);
    return loweredMime === imageMimeForExt(ext);
  }
  return false;
}

/**
 * glob 整文件名匹配（大小写不敏感）：* 任意长度（含空）、? 单字符，
 * 其余字符按字面量；锚定整名（非子串包含）。截图排除规则用。
 */
export function globMatch(pattern: string, name: string): boolean {
  const loweredPattern: string = pattern.toLowerCase();
  let regexText: string = '^';
  for (let i = 0; i < loweredPattern.length; i++) {
    const ch: string = loweredPattern.charAt(i);
    if (ch === '*') {
      regexText += '.*';
    } else if (ch === '?') {
      regexText += '.';
    } else if (GLOB_ESCAPE_CHARS.indexOf(ch) >= 0) {
      regexText += `\\${ch}`;
    } else {
      regexText += ch;
    }
  }
  regexText += '$';
  return new RegExp(regexText).test(name.toLowerCase());
}
