/**
 * 接收门卫四档决策（B 稿 §2/§8.2）：off 恒拒、trusted_only 白名单、
 * ask 信任即放行否则进待确认、full_access 直存。决策纯函数零依赖，
 * 信任态由设备注册表供给（信任与 PIN 记忆相互独立）。
 */

export enum AccessGate {
  OFF = 'off',
  TRUSTED_ONLY = 'trusted_only',
  ASK = 'ask',
  FULL_ACCESS = 'full_access'
}

export enum AccessDecision {
  REJECT,
  AWAIT_DECISION,
  ALLOW
}

/**
 * 四档×信任态决策矩阵：AWAIT_DECISION 对应会话进 awaiting_acceptance
 * （60s 决策超时链路）；REJECT/ALLOW 为即时判定。
 */
export function evaluateAccess(gate: AccessGate, senderTrusted: boolean): AccessDecision {
  if (gate === AccessGate.OFF) {
    return AccessDecision.REJECT;
  }
  if (gate === AccessGate.TRUSTED_ONLY) {
    return senderTrusted ? AccessDecision.ALLOW : AccessDecision.REJECT;
  }
  if (gate === AccessGate.ASK) {
    return senderTrusted ? AccessDecision.ALLOW : AccessDecision.AWAIT_DECISION;
  }
  // FULL_ACCESS：信任与否恒放行
  return AccessDecision.ALLOW;
}
