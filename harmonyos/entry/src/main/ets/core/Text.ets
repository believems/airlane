/**
 * UTF-8 编解码纯函数层：协议引擎字节/文本转换单源（发现报文与 HTTP 线体
 * 共用）。纯 ArkTS 零依赖实现——host 单测运行时的 util.TextEncoder/TextDecoder
 * 为桩实现（encodeInto 恒返空数组），纯函数形态保证逻辑层宿主机可验。
 * 编码语义对齐 WHATWG UTF-8：补充平面码点经 UTF-16 代理对合成，孤立代理项
 * 与非法字节以 U+FFFD 替换字符容错。
 */

export function encodeUtf8(text: string): Uint8Array {
  const bytes: number[] = [];
  let i: number = 0;
  while (i < text.length) {
    let code: number = text.charCodeAt(i);
    i += 1;
    if (code >= 0xD800 && code <= 0xDBFF && i < text.length) {
      const low: number = text.charCodeAt(i);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
        i += 1;
      }
    }
    if (code >= 0xD800 && code <= 0xDFFF) {
      code = 0xFFFD;
    }
    if (code < 0x80) {
      bytes.push(code);
    } else if (code < 0x800) {
      bytes.push(0xC0 | (code >> 6), 0x80 | (code & 0x3F));
    } else if (code < 0x10000) {
      bytes.push(0xE0 | (code >> 12), 0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F));
    } else {
      bytes.push(0xF0 | (code >> 18), 0x80 | ((code >> 12) & 0x3F),
        0x80 | ((code >> 6) & 0x3F), 0x80 | (code & 0x3F));
    }
  }
  return new Uint8Array(bytes);
}

export function decodeUtf8(bytes: Uint8Array): string {
  let text: string = '';
  let i: number = 0;
  while (i < bytes.length) {
    const b0: number = bytes[i];
    if (b0 < 0x80) {
      text += String.fromCharCode(b0);
      i += 1;
      continue;
    }
    let extra: number = 0;
    let code: number = 0;
    let lower: number = 0x80;
    let upper: number = 0xBF;
    if (b0 >= 0xC2 && b0 <= 0xDF) {
      extra = 1;
      code = b0 & 0x1F;
    } else if (b0 >= 0xE0 && b0 <= 0xEF) {
      extra = 2;
      code = b0 & 0x0F;
      if (b0 === 0xE0) {
        lower = 0xA0;
      }
      if (b0 === 0xED) {
        upper = 0x9F;
      }
    } else if (b0 >= 0xF0 && b0 <= 0xF4) {
      extra = 3;
      code = b0 & 0x07;
      if (b0 === 0xF0) {
        lower = 0x90;
      }
      if (b0 === 0xF4) {
        upper = 0x8F;
      }
    }
    if (extra === 0) {
      text += String.fromCharCode(0xFFFD);
      i += 1;
      continue;
    }
    let valid: boolean = true;
    let j: number = i + 1;
    for (let k: number = 0; k < extra; k++) {
      if (j >= bytes.length) {
        valid = false;
        break;
      }
      const bk: number = bytes[j];
      const lo: number = k === 0 ? lower : 0x80;
      const hi: number = k === 0 ? upper : 0xBF;
      if (bk < lo || bk > hi) {
        valid = false;
        break;
      }
      code = (code << 6) | (bk & 0x3F);
      j += 1;
    }
    if (!valid) {
      text += String.fromCharCode(0xFFFD);
      i += 1;
      continue;
    }
    i = j;
    if (code >= 0x10000) {
      const offset: number = code - 0x10000;
      text += String.fromCharCode(0xD800 + (offset >> 10), 0xDC00 + (offset & 0x3FF));
    } else {
      text += String.fromCharCode(code);
    }
  }
  return text;
}
