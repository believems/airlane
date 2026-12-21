import localUnitTest from './LocalUnit.test';
import pocTransferMachineTest from './PocTransferMachine.test';
import pocStagingTest from './PocStaging.test';
import pocClipboardRulesTest from './PocClipboardRules.test';
import pocQrTest from './PocQr.test';
import pocShareRulesTest from './PocShareRules.test';

export default function testsuite() {
  localUnitTest();
  pocTransferMachineTest();
  pocStagingTest();
  pocClipboardRulesTest();
  pocQrTest();
  pocShareRulesTest();
}
