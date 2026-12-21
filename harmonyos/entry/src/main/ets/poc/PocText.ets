/**
 * UTF-8 编解码兼容壳：逻辑单源在 core/Text，本文件向自检台保留件提供
 * Poc 前缀入口。pocEncodeUtf8 为别名导出；pocDecodeUtf8 收 ArrayBuffer
 * （socket 接收回调载荷形态），转 Uint8Array 视图委托 core 层。
 */
import { decodeUtf8 } from '../core/Text';

export { encodeUtf8 as pocEncodeUtf8 } from '../core/Text';

export function pocDecodeUtf8(data: ArrayBuffer): string {
  return decodeUtf8(new Uint8Array(data));
}
