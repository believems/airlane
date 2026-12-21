/**
 * 剪贴板负载判定纯函数（对齐双端会话约定，单测直测）：
 * 文本=整会话单文件 clipboard.txt 或 10-13 位纯数字名.txt + text/plain；
 * 图片=四形态命名（clipboard.png / clipboard-image.<ext> /
 * Mac_Clipboard_<数字>.png / clipboard_ 前缀）+ mime 匹配；
 * 一律 ≤64MB、大小写不敏感。globMatch 供截图排除规则整名匹配。
 */

export const POC_CLIPBOARD_MAX_BYTES = 67108864;

const POC_TEXT_MIME = 'text/plain';
const POC_TIMESTAMP_NAME_PATTERN = /^[0-9]{10,13}\.txt$/;
const POC_MAC_CLIPBOARD_PATTERN = /^mac_clipboard_[0-9]+\.png$/;
const POC_CLIPBOARD_PREFIX_PATTERN = /^clipboard_.+\.(png|jpg|jpeg|gif|bmp)$/;
const POC_GLOB_ESCAPE_CHARS = '\\^$.|+()[]{}';

/**
 * 图片扩展名 → mime 映射（jpg/jpeg 同归 image/jpeg）。
 */
function pocImageMimeForExt(ext: string): string {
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

function pocSizeWithinLimit(size: number): boolean {
  return Number.isFinite(size) && size >= 0 && size <= POC_CLIPBOARD_MAX_BYTES;
}

/**
 * 文本负载判定：mime=text/plain + 文件名 clipboard.txt 或
 * 10-13 位纯数字名.txt（会话时间戳形态）+ ≤64MB，大小写不敏感。
 * 「整会话单文件」由剪贴板会话天然保证（一次导入只取单记录）。
 */
export function isClipboardTextPayload(fileName: string, mime: string, size: number): boolean {
  if (mime.toLowerCase() !== POC_TEXT_MIME || !pocSizeWithinLimit(size)) {
    return false;
  }
  const name: string = fileName.toLowerCase();
  return name === 'clipboard.txt' || POC_TIMESTAMP_NAME_PATTERN.test(name);
}

/**
 * 图片负载判定（四形态，大小写不敏感，mime 须与扩展名匹配，≤64MB）：
 * ① clipboard.png；② clipboard-image.<png|jpg|bmp|gif>；
 * ③ Mac_Clipboard_<数字>.png；④ clipboard_ 前缀 + <png|jpg|jpeg|gif|bmp>。
 */
export function isClipboardImagePayload(fileName: string, mime: string, size: number): boolean {
  if (!pocSizeWithinLimit(size)) {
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
    return loweredMime === pocImageMimeForExt(ext);
  }
  if (POC_MAC_CLIPBOARD_PATTERN.test(name)) {
    return loweredMime === 'image/png';
  }
  if (POC_CLIPBOARD_PREFIX_PATTERN.test(name)) {
    const ext: string = name.substring(name.lastIndexOf('.') + 1);
    return loweredMime === pocImageMimeForExt(ext);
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
    } else if (POC_GLOB_ESCAPE_CHARS.indexOf(ch) >= 0) {
      regexText += `\\${ch}`;
    } else {
      regexText += ch;
    }
  }
  regexText += '$';
  return new RegExp(regexText).test(name.toLowerCase());
}
