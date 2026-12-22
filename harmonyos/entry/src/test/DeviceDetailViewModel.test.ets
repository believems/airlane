import { describe, it, expect } from '@ohos/hypium';
import { PeerView } from '../main/ets/runtime/Snapshot';
import { PeerNote } from '../main/ets/store/StoreSchema';
import { pinMemoryState, peerNoteForRename } from '../main/ets/ui/viewmodel/DeviceDetailViewModel';

function peer(fingerprint: string, manual: boolean): PeerView {
  const view: PeerView = {
    fingerprint: fingerprint,
    alias: 'PeerAlias',
    noteAlias: null,
    deviceModel: 'Model',
    deviceType: 'mobile',
    address: '192.168.1.2',
    port: 53317,
    online: true,
    trusted: false,
    favorite: false,
    lastSeenMs: 0,
    manual: manual
  };
  return view;
}

export default function deviceDetailViewModelTest() {
  describe('deviceDetailViewModelTest', () => {
    it('pinMemoryState_twoStateD8', 0, () => {
      // 已记住：指纹在记忆全集
      expect(pinMemoryState(['fp-a', 'fp-b'], 'fp-a')).assertEqual('remembered');
      // 未知：指纹不在全集（含空集）
      expect(pinMemoryState(['fp-a', 'fp-b'], 'fp-c')).assertEqual('unknown');
      expect(pinMemoryState([], 'fp-a')).assertEqual('unknown');
    });

    it('peerNoteForRename_clearAndManualPreserve', 0, () => {
      // 改名：noteAlias 落新值，manual/address/port 承袭
      const manualPeer: PeerView = peer('fp-m', true);
      const renamed: PeerNote = peerNoteForRename(manualPeer, '  MyNote  ');
      expect(renamed.fingerprint).assertEqual('fp-m');
      expect(renamed.noteAlias).assertEqual('MyNote');
      expect(renamed.manual).assertTrue();
      expect(renamed.address).assertEqual('192.168.1.2');
      expect(renamed.port).assertEqual(53317);
      // 留空（含纯空白）=清除恢复对端别名（noteAlias=null）
      const cleared: PeerNote = peerNoteForRename(manualPeer, '   ');
      expect(cleared.noteAlias).assertNull();
      expect(cleared.manual).assertTrue();
      // 非手动设备改名不引入 manual 位
      const discovered: PeerNote = peerNoteForRename(peer('fp-d', false), 'Note');
      expect(discovered.manual).assertFalse();
      expect(discovered.noteAlias).assertEqual('Note');
    });
  });
}
