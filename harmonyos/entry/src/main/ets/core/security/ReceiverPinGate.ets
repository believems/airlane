/**
 * 接收 PIN 门与入站拒绝判序（B 稿 §8.1/§7，protocol.md PIN 验证口径）：
 * 校验点在 prepare-upload 入口（?pin=，错误/缺失 401）；payload 指纹空 403 先于
 * PIN 401 先于访问策略（payload 身份 fail-closed）。PIN 值永不入日志/事件/错误消息。
 */

export interface PinCheckInputs {
  pinEnabled: boolean;
  storedPin: string | null;
  submittedPin: string | null;
}

/**
 * PIN 三分支判定：
 * ① pinEnabled 关→放行；
 * ② 启用且存储非空码→与提交值严格比对（错码/缺失拒）；
 * ③ 启用但码不可得（null/空串——读取失败按未配置处理）→放行，
 *    fail-open 防锁死，与「启用未设码」共用分支。
 */
export function checkReceiverPin(inputs: PinCheckInputs): boolean {
  if (!inputs.pinEnabled) {
    return true;
  }
  const stored: string | null = inputs.storedPin;
  if (stored === null || stored === '') {
    return true;
  }
  return inputs.submittedPin === stored;
}

/**
 * 入站拒绝判序单源（netstack 路由消费）：payload 指纹空→403 先行
 * （此时不看 pinOk，fail-closed）；指纹非空而 PIN 不过→401；两者过→0 放行交门卫。
 */
export function inboundRejectStatus(fingerprintPresent: boolean, pinOk: boolean): number {
  if (!fingerprintPresent) {
    return 403;
  }
  if (!pinOk) {
    return 401;
  }
  return 0;
}
