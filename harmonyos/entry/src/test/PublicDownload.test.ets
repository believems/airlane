import { describe, it, expect } from '@ohos/hypium';
import { planSandboxMigration, SandboxMigrationPlan, MigrationMove } from '../main/ets/runtime/SandboxMigration';
import { badgeDomain, SavedBadgeDomain } from '../main/ets/ui/viewmodel/DoneBadge';

/**
 * 停机坪（公共下载落地）host 断言面：planSandboxMigration 纯函数五档
 * （空目录/重名冲突串行递增/单失败幂等基础面/含 *.part 输入排除/活跃会话
 * 门控）＋badgeDomain 落盘域三态判定。引擎编排流（ensure/probe/自愈环/
 * fallback 跃迁沿/迁移执行与历史改写）钉在 EngineRuntime.test 停机坪族。
 */
function planOf(sandboxNames: string[], publicNames: string[], activeInboundSession: boolean): SandboxMigrationPlan {
  return planSandboxMigration({
    sandboxNames: sandboxNames,
    publicNames: publicNames,
    activeInboundSession: activeInboundSession
  });
}

function movePairs(plan: SandboxMigrationPlan): string[] {
  const pairs: string[] = [];
  for (const move of plan.moves as MigrationMove[]) {
    pairs.push(`${move.sourceName}->${move.targetName}`);
  }
  return pairs;
}

export default function publicDownloadTest() {
  describe('PublicDownloadTest', () => {
    it('plan_emptySandboxZeroMoves', 0, () => {
      // 档① 空目录：零动作计划（幂等重入直至清零）
      const plan: SandboxMigrationPlan = planOf([], [], false);
      expect(plan.deferred).assertFalse();
      expect(plan.moves.length).assertEqual(0);
    });

    it('plan_simpleCopyKeepsNames', 0, () => {
      // 无冲突同名直迁
      const plan: SandboxMigrationPlan = planOf(['a.txt', 'b.pdf'], [], false);
      expect(plan.deferred).assertFalse();
      const pairs: string[] = movePairs(plan);
      expect(pairs.length).assertEqual(2);
      expect(pairs).assertContain('a.txt->a.txt');
      expect(pairs).assertContain('b.pdf->b.pdf');
    });

    it('plan_conflictRenameSerialIncrement', 0, () => {
      // 档② 重名冲突：对公共现有名单「stem (N)」插扩展名前串行递增取首个空位
      //（makeConflictFreeName 单源「stem (N).ext」形态）
      const plan: SandboxMigrationPlan = planOf(['r.txt'], ['r.txt'], false);
      expect(movePairs(plan)).assertContain('r.txt->r (1).txt');
      const plan2: SandboxMigrationPlan = planOf(['r.txt'], ['r.txt', 'r (1).txt'], false);
      expect(movePairs(plan2)).assertContain('r.txt->r (2).txt');
    });

    it('plan_inBatchCollisionAvoidsMutualOverwrite', 0, () => {
      // 批内同 stem 文件互撞：计划序进 occupied（对照集含已计划目标）——
      // r.txt→r (1).txt 占位后，既有 r (1).txt 顺延 r (1) (1).txt 不互覆
      const plan: SandboxMigrationPlan = planOf(['r.txt', 'r (1).txt'], ['r.txt'], false);
      const pairs: string[] = movePairs(plan);
      expect(pairs).assertContain('r.txt->r (1).txt');
      expect(pairs).assertContain('r (1).txt->r (1) (1).txt');
    });

    it('plan_partFilesExcluded', 0, () => {
      // 档③ 含 *.part 输入排除（在途会话半成品终态由 Staging.finish 原路径收尾）
      const plan: SandboxMigrationPlan = planOf(['a.txt.part', 'b.zip.part'], [], false);
      const pairs: string[] = movePairs(plan);
      expect(pairs.length).assertEqual(0);
    });

    it('plan_partSuffixOnlyExactMatchExcluded', 0, () => {
      // .part 后缀精确匹配排除；含 .part 子串的非半成品不误排
      const plan: SandboxMigrationPlan = planOf(['parties.list', 'x.part'], [], false);
      const pairs: string[] = movePairs(plan);
      expect(pairs).assertContain('parties.list->parties.list');
      expect(pairs.length).assertEqual(1);
    });

    it('plan_activeInboundSessionDefers', 0, () => {
      // 档④ 活跃会话门控：deferred=true 零动作（延后至下一前台，防删源打断 openStaging）
      const plan: SandboxMigrationPlan = planOf(['a.txt'], [], true);
      expect(plan.deferred).assertTrue();
      expect(plan.moves.length).assertEqual(0);
    });

    it('plan_idempotentReentryClearsToZero', 0, () => {
      // 档⑤ 幂等重入：首轮迁 a.txt 后公共名单含 a.txt，二轮空清单（源已清）
      const first: SandboxMigrationPlan = planOf(['a.txt'], [], false);
      expect(first.moves.length).assertEqual(1);
      const second: SandboxMigrationPlan = planOf([], ['a.txt'], false);
      expect(second.moves.length).assertEqual(0);
    });

    it('badge_publicPrefixMatch', 0, () => {
      const domain: SavedBadgeDomain = badgeDomain('/storage/Users/currentUser/Download/com.believems.hmos.airlane/a.pdf',
        '/storage/Users/currentUser/Download/com.believems.hmos.airlane');
      expect(domain).assertEqual('public');
    });

    it('badge_sandboxPathNeverMatchesPublicRoot', 0, () => {
      // 沙箱 filesDir 路径恒不匹配公共前缀（前缀判定如实分域）
      const domain: SavedBadgeDomain = badgeDomain('/data/app/el2/100/base/x/haps/entry/files/Download/AirLane/a.pdf',
        '/storage/Users/currentUser/Download/com.believems.hmos.airlane');
      expect(domain).assertEqual('sandbox');
    });

    it('badge_sandboxWhenRootEmpty', 0, () => {
      // 停机坪未激活（root=''）：一律沙箱域（不误显公共）
      const domain: SavedBadgeDomain = badgeDomain('/storage/anything/a.pdf', '');
      expect(domain).assertEqual('sandbox');
    });

    it('badge_noneForEmptyPath', 0, () => {
      expect(badgeDomain('', '/storage/root')).assertEqual('none');
    });
  });
}
