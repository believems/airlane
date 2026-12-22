/**
 * S11 Web 分享链接构造纯函数（host 单测直测）：token 空→裸链接／非空→
 * /t/<token> 路径段（B 稿 §8.3 令牌本体即 URL 路径段，属非秘密设置 UI 呈现；
 * 日志面一律脱敏 /t/<redacted>，断言只比对长度/字符集/等值性）。
 * M6 呈现面注记：访问令牌 8 位（WEB_TOKEN_LENGTH，B 稿钉值；macOS 母本默认
 * 6 位——鸿蒙按 B 稿 8 定档，跨端差异如实呈现不误导位数预期）。
 */
import { WEB_SHARE_PORT } from '../../runtime/WebShareLogic';

/** 分享链接两形态：口令关（token 空）=裸 http://<ip>:53319／口令开=携 /t/<token>。 */
export function webShareLink(ip: string, token: string): string {
  const base: string = `http://${ip}:${WEB_SHARE_PORT}`;
  return token === '' ? base : `${base}/t/${token}`;
}