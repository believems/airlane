/**
 * 系统分享载荷判定纯函数（零 kit 依赖，单测直跑）：
 * 三载荷分流（纯文本 / 单文件 uri / 多文件 uri）+ 经典 sendData 隐式
 * Want 直解（ability.params.stream uri 列表 + ability.params.text 文本）+
 * 空载荷回链资格判定（EMPTY 不进 S04 回链）。
 * 接收侧 ShareExtensionAbility 与发起侧共用键表；面板投递键名真机实证校准。
 */
export const SHARE_KEY_STREAM = 'ability.params.stream';
export const SHARE_KEY_TEXT = 'ability.params.text';
export const SHARE_MIME_TEXT = 'text/plain';

export enum SharePayloadKind {
  TEXT = 'text',
  SINGLE_URI = 'singleUri',
  MULTI_URI = 'multiUri',
  EMPTY = 'empty'
}

export interface SharePayload {
  kind: SharePayloadKind;
  text: string;
  uris: string[];
}

/**
 * 纯函数：三载荷分流。uri 数优先（>1 多文件 / =1 单文件），
 * 无 uri 时按文本有无落 TEXT / EMPTY。
 */
export function shareClassify(text: string, uris: string[]): SharePayload {
  let kind: SharePayloadKind = SharePayloadKind.EMPTY;
  if (uris.length > 1) {
    kind = SharePayloadKind.MULTI_URI;
  } else if (uris.length === 1) {
    kind = SharePayloadKind.SINGLE_URI;
  } else if (text.length > 0) {
    kind = SharePayloadKind.TEXT;
  }
  const payload: SharePayload = { kind: kind, text: text, uris: uris };
  return payload;
}

/**
 * 纯函数：经典 sendData 隐式 Want 直解。
 * uri 列表取 ability.params.stream（string[] 或单 string），want.uri
 * 在非 text/plain 时补入（去重）；文本取 ability.params.text，未命中且
 * type=text/plain 时回退 want.uri 承载的文本内容。
 */
export function shareExtractFromWant(parameters: Record<string, Object> | undefined,
  wantUri: string, wantType: string): SharePayload {
  const uris: string[] = [];
  let text: string = '';
  if (parameters !== undefined) {
    const streamValue: Object | undefined = parameters[SHARE_KEY_STREAM];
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
    const textValue: Object | undefined = parameters[SHARE_KEY_TEXT];
    if (textValue !== undefined && typeof textValue === 'string') {
      text = textValue as string;
    }
  }
  if (wantUri.length > 0 && wantType !== SHARE_MIME_TEXT && uris.indexOf(wantUri) < 0) {
    uris.push(wantUri);
  }
  if (text.length === 0 && wantType === SHARE_MIME_TEXT && wantUri.length > 0) {
    text = wantUri;
  }
  return shareClassify(text, uris);
}

/** 回链资格判定：空载荷不进 S04 回链（其余三形全过）。 */
export function shareHandoffEligible(payload: SharePayload): boolean {
  return payload.kind !== SharePayloadKind.EMPTY;
}