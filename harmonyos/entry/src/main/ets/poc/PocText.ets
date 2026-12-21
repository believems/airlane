import { util } from '@kit.ArkTS';

export function pocDecodeUtf8(data: ArrayBuffer): string {
  return new util.TextDecoder('utf-8').decodeToString(new Uint8Array(data));
}

export function pocEncodeUtf8(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}
