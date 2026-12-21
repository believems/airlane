/**
 * 系统分享载荷判定纯函数（零 kit 依赖，单测直跑）：
 * 三载荷分流（纯文本 / 单文件 uri / 多文件 uri）+ 经典 sendData 隐式
 * Want 直解（ability.params.stream uri 列表 + ability.params.text 文本）。
 * 接收侧 ShareExtensionAbility 与发起侧共用键表；面板真实投递键名实测后置。
 */
export const POC_SHARE_KEY_STREAM = 'ability.params.stream';
export const POC_SHARE_KEY_TEXT = 'ability.params.text';
export const POC_SHARE_MIME_TEXT = 'text/plain';

export enum PocSharePayloadKind {
  TEXT = 'text',
  SINGLE_URI = 'singleUri',
  MULTI_URI = 'multiUri',
  EMPTY = 'empty'
}

export interface PocSharePayload {
  kind: PocSharePayloadKind;
  text: string;
  uris: string[];
}

/**
 * 纯函数：三载荷分流。uri 数优先（>1 多文件 / =1 单文件），
 * 无 uri 时按文本有无落 TEXT / EMPTY。
 */
export function pocShareClassify(text: string, uris: string[]): PocSharePayload {
  let kind: PocSharePayloadKind = PocSharePayloadKind.EMPTY;
  if (uris.length > 1) {
    kind = PocSharePayloadKind.MULTI_URI;
  } else if (uris.length === 1) {
    kind = PocSharePayloadKind.SINGLE_URI;
  } else if (text.length > 0) {
    kind = PocSharePayloadKind.TEXT;
  }
  const payload: PocSharePayload = { kind: kind, text: text, uris: uris };
  return payload;
}

/**
 * 纯函数：经典 sendData 隐式 Want 直解。
 * uri 列表取 ability.params.stream（string[] 或单 string），want.uri
 * 在非 text/plain 时补入（去重）；文本取 ability.params.text，未命中且
 * type=text/plain 时回退 want.uri 承载的文本内容。
 */
export function pocShareExtractFromWant(parameters: Record<string, Object> | undefined,
  wantUri: string, wantType: string): PocSharePayload {
  const uris: string[] = [];
  let text: string = '';
  if (parameters !== undefined) {
    const streamValue: Object | undefined = parameters[POC_SHARE_KEY_STREAM];
    if (streamValue !== undefined) {
      if (Array.isArray(streamValue)) {
        const items: Object[] = streamValue as Object[];
        for (const item of items) {
          if (typeof item === 'string') {
            const uri: string = item as string;
            if (uri.length > 0) {
              uris.push(uri);
            }
          }
        }
      } else if (typeof streamValue === 'string') {
        const uri: string = streamValue as string;
        if (uri.length > 0) {
          uris.push(uri);
        }
      }
    }
    const textValue: Object | undefined = parameters[POC_SHARE_KEY_TEXT];
    if (textValue !== undefined && typeof textValue === 'string') {
      text = textValue as string;
    }
  }
  if (wantUri.length > 0 && wantType !== POC_SHARE_MIME_TEXT && uris.indexOf(wantUri) < 0) {
    uris.push(wantUri);
  }
  if (text.length === 0 && wantType === POC_SHARE_MIME_TEXT && wantUri.length > 0) {
    text = wantUri;
  }
  return pocShareClassify(text, uris);
}
