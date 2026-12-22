import { describe, it, expect } from '@ohos/hypium';
import { PeerView } from '../main/ets/runtime/Snapshot';
import { sortedPeerViews, manualPeerInputError } from '../main/ets/ui/viewmodel/HomeViewModel';

function peer(fingerprint: string, online: boolean, favorite: boolean): PeerView {
  const view: PeerView = {
    fingerprint: fingerprint,
    alias: fingerprint,
    noteAlias: null,
    deviceModel: 'Model',
    deviceType: 'mobile',
    address: '192.168.1.2',
    port: 53317,
    online: online,
    trusted: false,
    favorite: favorite,
    lastSeenMs: 0,
    manual: false
  };
  return view;
}

const FP64 = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90';

export default function homeViewModelTest() {
  describe('homeViewModelTest', () => {
    it('sortedPeerViews_favoriteFirstOfflineBottom', 0, () => {
      const input: PeerView[] = [
        peer('online-rest-1', true, false),
        peer('online-fav', true, true),
        peer('offline-fav', false, true),
        peer('offline-rest', false, false),
        peer('online-rest-2', true, false)
      ];
      const sorted: PeerView[] = sortedPeerViews(input);
      expect(sorted.map((p: PeerView): string => p.fingerprint).join(','))
        .assertEqual('online-fav,online-rest-1,online-rest-2,offline-fav,offline-rest');
    });

    it('sortedPeerViews_stableWithinPartition', 0, () => {
      const input: PeerView[] = [
        peer('b', true, false),
        peer('a', true, false),
        peer('c', true, false)
      ];
      const sorted: PeerView[] = sortedPeerViews(input);
      expect(sorted.map((p: PeerView): string => p.fingerprint).join(',')).assertEqual('b,a,c');
    });

    it('manualPeerInputError_validTriple', 0, () => {
      expect(manualPeerInputError('192.168.1.21', '53317', FP64)).assertEqual('');
      expect(manualPeerInputError(' 10.0.0.1 ', ' 1 ', FP64.toUpperCase())).assertEqual('');
    });

    it('manualPeerInputError_addressBranch', 0, () => {
      expect(manualPeerInputError('999.1.1.1', '53317', FP64)).assertEqual('manual_err_address');
      expect(manualPeerInputError('abc', '53317', FP64)).assertEqual('manual_err_address');
      expect(manualPeerInputError('1.2.3', '53317', FP64)).assertEqual('manual_err_address');
      expect(manualPeerInputError('', '53317', FP64)).assertEqual('manual_err_address');
    });

    it('manualPeerInputError_portBranch', 0, () => {
      expect(manualPeerInputError('192.168.1.21', '0', FP64)).assertEqual('manual_err_port');
      expect(manualPeerInputError('192.168.1.21', '70000', FP64)).assertEqual('manual_err_port');
      expect(manualPeerInputError('192.168.1.21', 'abc', FP64)).assertEqual('manual_err_port');
      expect(manualPeerInputError('192.168.1.21', '65535', FP64)).assertEqual('');
    });

    it('manualPeerInputError_fingerprintBranch', 0, () => {
      expect(manualPeerInputError('192.168.1.21', '53317', FP64.substring(1))).assertEqual('manual_err_fingerprint');
      expect(manualPeerInputError('192.168.1.21', '53317', `${FP64}0`)).assertEqual('manual_err_fingerprint');
      expect(manualPeerInputError('192.168.1.21', '53317', 'zz')).assertEqual('manual_err_fingerprint');
      expect(manualPeerInputError('192.168.1.21', '53317', '')).assertEqual('manual_err_fingerprint');
    });
  });
}
