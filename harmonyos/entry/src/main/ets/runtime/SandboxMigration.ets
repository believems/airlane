/**
 * 沙箱存量迁移计划纯函数（runtime 装配编排层，host 可验）：停机坪激活成功后
 * 一次性全量迁移的编排计划单源——*.part 在途半成品排除（其终态由 Staging.finish
 * 原路径收尾）、活跃入站会话门控（有会话延后至下一前台，防迁移与在途落盘竞态
 * 打断 openStaging 半成品）、逐文件 makeConflictFreeName 冲突重命名（对公共目录
 * 现有名单＋本批已计划目标名单）。执行与幂等（存在即跳/单失败不阻断/可重入
 * 直至清零）归引擎编排面，本件零设备 API 直依。
 */
import { makeConflictFreeName } from '../core/transfer/Staging';

/** 迁移逐文件动作（sourceName=沙箱文件名；targetName=公共目录终名）。 */
export interface MigrationMove {
  sourceName: string;
  targetName: string;
}

export interface SandboxMigrationInput {
  /** 沙箱落盘根清单（含 .part 在途半成品）。 */
  sandboxNames: string[];
  /** 公共目录现有名单（冲突改名的对照集）。 */
  publicNames: string[];
  /** 活跃入站会话门控（true=延后至下一前台时机，零动作计划）。 */
  activeInboundSession: boolean;
}

export interface SandboxMigrationPlan {
  /** true=活跃会话在途延后（moves 恒空）。 */
  deferred: boolean;
  moves: MigrationMove[];
}

const PART_SUFFIX = '.part';

/**
 * 迁移计划：活跃会话在途→deferred（延后）；否则排除 *.part 后逐文件冲突
 * 改名（对照公共现有名单＋本批已计划目标，防批内同名互撞）。空目录/无新文件
 * 返回零动作计划（幂等重入直至清零）。
 */
export function planSandboxMigration(input: SandboxMigrationInput): SandboxMigrationPlan {
  if (input.activeInboundSession) {
    const deferredPlan: SandboxMigrationPlan = { deferred: true, moves: [] };
    return deferredPlan;
  }
  const occupied: Set<string> = new Set<string>();
  for (const name of input.publicNames) {
    occupied.add(name);
  }
  const moves: MigrationMove[] = [];
  for (const name of input.sandboxNames) {
    if (name.endsWith(PART_SUFFIX)) {
      continue;
    }
    const target: string = makeConflictFreeName(occupied, name);
    const move: MigrationMove = { sourceName: name, targetName: target };
    moves.push(move);
    occupied.add(target);
  }
  const plan: SandboxMigrationPlan = { deferred: false, moves: moves };
  return plan;
}
