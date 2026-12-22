import { describe, it, expect } from '@ohos/hypium';
import { mimeFromFileName, composeCanSend, fileNameFromUri,
  clipboardTextPayload, clipboardImagePayload, ComposePayload } from '../main/ets/ui/viewmodel/ComposeViewModel';
import { ClipboardTextImport, ClipboardImageImport } from '../main/ets/runtime/ClipboardSync';
import { encodeUtf8 } from '../main/ets/core/Text';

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

    it('clipboardTextPayload_wrapsPreview', 0, () => {
      const text: string = '你好 AirLane 剪贴板文本';
      const imported: ClipboardTextImport = {
        ok: true, text: text, byteLength: encodeUtf8(text).byteLength, rejectReason: ''
      };
      const payload: ComposePayload = clipboardTextPayload(imported, 'clip-text-1', '/cache/clipboard.txt');
      expect(payload.files.length).assertEqual(1);
      expect(payload.files[0].id).assertEqual('clip-text-1');
      expect(payload.files[0].fileName).assertEqual('clipboard.txt');
      expect(payload.files[0].fileType).assertEqual('text/plain');
      expect(payload.files[0].size).assertEqual(imported.byteLength);
      expect(payload.files[0].preview).assertEqual(text);
      expect(payload.fileSources['clip-text-1']).assertEqual('/cache/clipboard.txt');
      expect(payload.totalBytes).assertEqual(imported.byteLength);
    });

    it('clipboardImagePayload_omitsPreview', 0, () => {
      const imported: ClipboardImageImport = {
        ok: true, path: '/cache/clipboard.png', size: 2048, width: 32, height: 16, rejectReason: ''
      };
      const payload: ComposePayload = clipboardImagePayload(imported, 'clip-image-1');
      expect(payload.files.length).assertEqual(1);
      expect(payload.files[0].id).assertEqual('clip-image-1');
      expect(payload.files[0].fileName).assertEqual('clipboard.png');
      expect(payload.files[0].fileType).assertEqual('image/png');
      expect(payload.files[0].size).assertEqual(2048);
      expect(payload.files[0].preview).assertNull();
      expect(payload.fileSources['clip-image-1']).assertEqual('/cache/clipboard.png');
      expect(payload.totalBytes).assertEqual(2048);
    });
  });
}
