import { describe, it, expect } from '@ohos/hypium';
import { makeConflictFreeName } from '../main/ets/poc/transfer/PocStaging';

function pocNameSet(names: string[]): Set<string> {
  const set: Set<string> = new Set<string>();
  for (const name of names) {
    set.add(name);
  }
  return set;
}

/**
 * PocStaging 冲突重命名单测（纯函数形态）：staging 落盘链路的文件系统路径
 * 单测需设备侧 context（cacheDir 预置同名文件），本件先以假名集合直测
 * 「stem (N).ext」循环探测语义，运行后置。
 */
export default function pocStagingTest() {
  describe('PocStagingTest', () => {
    it('noConflict_returnsOriginalName', 0, () => {
      // 无冲突：原名直返
      const names: Set<string> = pocNameSet(['other.txt', 'b.jpg']);
      expect(makeConflictFreeName(names, 'a.txt')).assertEqual('a.txt');
    });

    it('singleConflict_appendsOne', 0, () => {
      // 单同名冲突：stem (1).ext
      const names: Set<string> = pocNameSet(['photo.jpg']);
      expect(makeConflictFreeName(names, 'photo.jpg')).assertEqual('photo (1).jpg');
    });

    it('chainedConflict_findsFirstFreeSlot', 0, () => {
      // 连环冲突：stem (1)/(2) 已占，取首个不存在的 stem (3).ext
      const names: Set<string> = pocNameSet(['a.txt', 'a (1).txt', 'a (2).txt']);
      expect(makeConflictFreeName(names, 'a.txt')).assertEqual('a (3).txt');
    });

    it('noExtension_wholeNameAsStem', 0, () => {
      // 无扩展名：整名作 stem
      const names: Set<string> = pocNameSet(['README']);
      expect(makeConflictFreeName(names, 'README')).assertEqual('README (1)');
      // 点前缀隐藏文件（点在首位）不视作扩展名分隔
      const hidden: Set<string> = pocNameSet(['.gitignore']);
      expect(makeConflictFreeName(hidden, '.gitignore')).assertEqual('.gitignore (1)');
    });

    it('multiDot_lastDotSplitsStemAndExt', 0, () => {
      // 多点文件：末点切分，stem 含中段
      const names: Set<string> = pocNameSet(['archive.tar.gz']);
      expect(makeConflictFreeName(names, 'archive.tar.gz')).assertEqual('archive.tar (1).gz');
    });

    it('emptySet_returnsOriginalName', 0, () => {
      // 空集合：必然无冲突
      const names: Set<string> = pocNameSet([]);
      expect(makeConflictFreeName(names, 'anything.bin')).assertEqual('anything.bin');
    });

    it('conflictCandidates_doNotCollideWithEachOther', 0, () => {
      // 探测连续性：依次对同名文件求名，产出 (1)(2)(3) 互不碰撞
      const names: Set<string> = pocNameSet(['doc.pdf']);
      const first: string = makeConflictFreeName(names, 'doc.pdf');
      expect(first).assertEqual('doc (1).pdf');
      names.add(first);
      const second: string = makeConflictFreeName(names, 'doc.pdf');
      expect(second).assertEqual('doc (2).pdf');
      names.add(second);
      const third: string = makeConflictFreeName(names, 'doc.pdf');
      expect(third).assertEqual('doc (3).pdf');
    });
  });
}
