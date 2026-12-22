import { describe, it, expect } from '@ohos/hypium';
import { mimeFromFileName, composeCanSend, fileNameFromUri } from '../main/ets/ui/viewmodel/ComposeViewModel';

export default function composeViewModelTest() {
  describe('composeViewModelTest', () => {
    it('mimeFromFileName_extensionMap', 0, () => {
      expect(mimeFromFileName('photo.png')).assertEqual('image/png');
      expect(mimeFromFileName('photo.JPG')).assertEqual('image/jpeg');
      expect(mimeFromFileName('notes.txt')).assertEqual('text/plain');
      expect(mimeFromFileName('report.pdf')).assertEqual('application/pdf');
      expect(mimeFromFileName('archive.zip')).assertEqual('application/zip');
      expect(mimeFromFileName('clip.mp4')).assertEqual('video/mp4');
      expect(mimeFromFileName('song.mp3')).assertEqual('audio/mpeg');
    });

    it('mimeFromFileName_unknownFallsBack', 0, () => {
      expect(mimeFromFileName('data.bin')).assertEqual('application/octet-stream');
      expect(mimeFromFileName('noext')).assertEqual('application/octet-stream');
      expect(mimeFromFileName('')).assertEqual('application/octet-stream');
    });

    it('composeCanSend_targetAndContentGate', 0, () => {
      expect(composeCanSend(0, 'file', 3, 0)).assertFalse();
      expect(composeCanSend(1, 'file', 0, 0)).assertFalse();
      expect(composeCanSend(1, 'file', 2, 0)).assertTrue();
      expect(composeCanSend(2, 'text', 0, 0)).assertFalse();
      expect(composeCanSend(2, 'text', 0, 5)).assertTrue();
    });

    it('fileNameFromUri_decodesLastSegment', 0, () => {
      expect(fileNameFromUri('file://docs/storage/Users/a%20b.txt')).assertEqual('a b.txt');
      expect(fileNameFromUri('file://docs/storage/photo.png')).assertEqual('photo.png');
    });
  });
}
