import { describe, it, expect } from '@ohos/hypium';
import { isClipboardTextPayload, isClipboardImagePayload, globMatch,
  CLIPBOARD_MAX_BYTES } from '../main/ets/runtime/ClipboardRules';

/**
 * 剪贴板负载判定纯函数单测：文本/图片四形态 + 大小写不敏感 +
 * 64MB 边界 + globMatch（* / ? / 大小写 / 整名锚定 / 字面量转义）。
 * 纯函数无设备依赖，本地单测直跑。
 */
export default function clipboardRulesTest() {
  describe('ClipboardRulesTest', () => {
    it('maxBytesConstant_is64MB', 0, () => {
      expect(CLIPBOARD_MAX_BYTES).assertEqual(67108864);
    });

    it('text_clipboardTxtName', 0, () => {
      // 形态一：clipboard.txt + text/plain
      expect(isClipboardTextPayload('clipboard.txt', 'text/plain', 128)).assertTrue();
    });

    it('text_timestampName10to13Digits', 0, () => {
      // 形态二：10-13 位纯数字名.txt（会话时间戳）
      expect(isClipboardTextPayload('1234567890.txt', 'text/plain', 10)).assertTrue();
      expect(isClipboardTextPayload('1234567890123.txt', 'text/plain', 10)).assertTrue();
      // 9 位 / 14 位越界拒收
      expect(isClipboardTextPayload('123456789.txt', 'text/plain', 10)).assertFalse();
      expect(isClipboardTextPayload('12345678901234.txt', 'text/plain', 10)).assertFalse();
      // 非纯数字（夹字母）拒收
      expect(isClipboardTextPayload('12345678a0.txt', 'text/plain', 10)).assertFalse();
    });

    it('text_caseInsensitive', 0, () => {
      // 文件名与 mime 大小写不敏感
      expect(isClipboardTextPayload('CLIPBOARD.TXT', 'TEXT/PLAIN', 128)).assertTrue();
      expect(isClipboardTextPayload('Clipboard.Txt', 'Text/Plain', 128)).assertTrue();
      expect(isClipboardTextPayload('1234567890.TXT', 'text/plain', 10)).assertTrue();
    });

    it('text_wrongMimeOrNameRejected', 0, () => {
      // mime 非 text/plain 拒收
      expect(isClipboardTextPayload('clipboard.txt', 'text/html', 128)).assertFalse();
      expect(isClipboardTextPayload('clipboard.txt', 'image/png', 128)).assertFalse();
      // 命名不符约定拒收
      expect(isClipboardTextPayload('note.txt', 'text/plain', 128)).assertFalse();
      expect(isClipboardTextPayload('clipboard.png', 'text/plain', 128)).assertFalse();
      // 扩展名不符（数字名须 .txt）
      expect(isClipboardTextPayload('1234567890.png', 'text/plain', 10)).assertFalse();
    });

    it('text_size64MBBoundary', 0, () => {
      // 恰好 64MB 放行，超一字节拒收
      expect(isClipboardTextPayload('clipboard.txt', 'text/plain', CLIPBOARD_MAX_BYTES)).assertTrue();
      expect(isClipboardTextPayload('clipboard.txt', 'text/plain', CLIPBOARD_MAX_BYTES + 1)).assertFalse();
      // 非法大小拒收
      expect(isClipboardTextPayload('clipboard.txt', 'text/plain', -1)).assertFalse();
      expect(isClipboardTextPayload('clipboard.txt', 'text/plain', Number.NaN)).assertFalse();
    });

    it('textPayload_multiFileSessionNotJudgedHere', 0, () => {
      // 口径钉死：判定函数仅接受单文件元数据形态（fileName/mime/size 三元组），
      // 整会话单文件门槛（files.length===1 且 saved.length===1）由收向写回编排
      // clipboardWritebackPlan 消费——多文件会话不进本函数判定，此处钉单文件判定本身
      expect(isClipboardTextPayload('clipboard.txt', 'text/plain', 10)).assertTrue();
      expect(isClipboardTextPayload('1234567890.txt', 'text/plain', 10)).assertTrue();
      expect(isClipboardTextPayload('note.txt', 'text/plain', 10)).assertFalse();
    });

    it('image_form1_clipboardPng', 0, () => {
      // 形态一：clipboard.png + image/png
      expect(isClipboardImagePayload('clipboard.png', 'image/png', 1024)).assertTrue();
      expect(isClipboardImagePayload('CLIPBOARD.PNG', 'IMAGE/PNG', 1024)).assertTrue();
      // mime 不符拒收
      expect(isClipboardImagePayload('clipboard.png', 'image/jpeg', 1024)).assertFalse();
    });

    it('image_form2_clipboardImageExt', 0, () => {
      // 形态二：clipboard-image.<png|jpg|bmp|gif>，mime 随扩展名
      expect(isClipboardImagePayload('clipboard-image.png', 'image/png', 1024)).assertTrue();
      expect(isClipboardImagePayload('clipboard-image.jpg', 'image/jpeg', 1024)).assertTrue();
      expect(isClipboardImagePayload('clipboard-image.bmp', 'image/bmp', 1024)).assertTrue();
      expect(isClipboardImagePayload('clipboard-image.gif', 'image/gif', 1024)).assertTrue();
      expect(isClipboardImagePayload('CLIPBOARD-IMAGE.JPG', 'IMAGE/JPEG', 1024)).assertTrue();
      // jpeg 不在形态二扩展名集（四形态口径 png|jpg|bmp|gif）
      expect(isClipboardImagePayload('clipboard-image.jpeg', 'image/jpeg', 1024)).assertFalse();
      // mime 与扩展名错配拒收
      expect(isClipboardImagePayload('clipboard-image.png', 'image/gif', 1024)).assertFalse();
    });

    it('image_form3_macClipboardDigits', 0, () => {
      // 形态三：Mac_Clipboard_<数字>.png + image/png
      expect(isClipboardImagePayload('Mac_Clipboard_1.png', 'image/png', 1024)).assertTrue();
      expect(isClipboardImagePayload('Mac_Clipboard_1734567890123.png', 'image/png', 1024)).assertTrue();
      expect(isClipboardImagePayload('mac_clipboard_42.PNG', 'IMAGE/PNG', 1024)).assertTrue();
      // 非数字尾巴拒收
      expect(isClipboardImagePayload('Mac_Clipboard_abc.png', 'image/png', 1024)).assertFalse();
      expect(isClipboardImagePayload('Mac_Clipboard_.png', 'image/png', 1024)).assertFalse();
      // 扩展名非 png 拒收
      expect(isClipboardImagePayload('Mac_Clipboard_1.jpg', 'image/jpeg', 1024)).assertFalse();
    });

    it('image_form4_clipboardUnderscorePrefix', 0, () => {
      // 形态四：clipboard_ 前缀 + png|jpg|jpeg|gif|bmp，mime 随扩展名
      expect(isClipboardImagePayload('clipboard_123.png', 'image/png', 1024)).assertTrue();
      expect(isClipboardImagePayload('clipboard_shot.jpg', 'image/jpeg', 1024)).assertTrue();
      expect(isClipboardImagePayload('clipboard_shot.jpeg', 'image/jpeg', 1024)).assertTrue();
      expect(isClipboardImagePayload('clipboard_a.gif', 'image/gif', 1024)).assertTrue();
      expect(isClipboardImagePayload('clipboard_a.bmp', 'image/bmp', 1024)).assertTrue();
      expect(isClipboardImagePayload('CLIPBOARD_X.PNG', 'image/png', 1024)).assertTrue();
      // 空词干拒收（clipboard_.png 无内容段）
      expect(isClipboardImagePayload('clipboard_.png', 'image/png', 1024)).assertFalse();
      // mime 错配拒收
      expect(isClipboardImagePayload('clipboard_a.png', 'image/jpeg', 1024)).assertFalse();
      // 扩展名集外拒收
      expect(isClipboardImagePayload('clipboard_a.webp', 'image/webp', 1024)).assertFalse();
    });

    it('image_unrelatedNameRejected', 0, () => {
      // 约定外命名一律拒收
      expect(isClipboardImagePayload('photo.png', 'image/png', 1024)).assertFalse();
      expect(isClipboardImagePayload('screenshot_1.png', 'image/png', 1024)).assertFalse();
      expect(isClipboardImagePayload('myclipboard.png', 'image/png', 1024)).assertFalse();
    });

    it('image_size64MBBoundary', 0, () => {
      // 恰好 64MB 放行，超一字节拒收（四形态同闸）
      expect(isClipboardImagePayload('clipboard.png', 'image/png', CLIPBOARD_MAX_BYTES)).assertTrue();
      expect(isClipboardImagePayload('clipboard.png', 'image/png', CLIPBOARD_MAX_BYTES + 1)).assertFalse();
      expect(isClipboardImagePayload('clipboard-image.jpg', 'image/jpeg', CLIPBOARD_MAX_BYTES + 1)).assertFalse();
      expect(isClipboardImagePayload('Mac_Clipboard_1.png', 'image/png', CLIPBOARD_MAX_BYTES + 1)).assertFalse();
      expect(isClipboardImagePayload('clipboard_a.png', 'image/png', -1)).assertFalse();
    });

    it('glob_starMatchesAnyIncludingEmpty', 0, () => {
      // * 任意长度（含空），跨点号
      expect(globMatch('Screenshot*', 'Screenshot_20261220_120000.png')).assertTrue();
      expect(globMatch('Screenshot*', 'Screenshot')).assertTrue();
      expect(globMatch('Screenshot*', 'Screenshot.png.bak')).assertTrue();
      expect(globMatch('*', 'anything.at.all')).assertTrue();
      expect(globMatch('*', '')).assertTrue();
    });

    it('glob_questionMatchesSingleChar', 0, () => {
      // ? 恰一字符，不匹配空也不匹配多字符
      expect(globMatch('img?.png', 'img1.png')).assertTrue();
      expect(globMatch('img?.png', 'img12.png')).assertFalse();
      expect(globMatch('img?.png', 'img.png')).assertFalse();
      expect(globMatch('???', 'abc')).assertTrue();
      expect(globMatch('???', 'ab')).assertFalse();
    });

    it('glob_caseInsensitive', 0, () => {
      // 大小写不敏感（模式与名字双向）
      expect(globMatch('SCREENSHOT*', 'screenshot_1.png')).assertTrue();
      expect(globMatch('screenshot*', 'SCREENSHOT_1.PNG')).assertTrue();
      expect(globMatch('Img?.PNG', 'iMg7.png')).assertTrue();
    });

    it('glob_wholeNameAnchored', 0, () => {
      // 整名锚定：非子串包含
      expect(globMatch('Screenshot*', 'MyScreenshot.png')).assertFalse();
      expect(globMatch('shot', 'screenshot.png')).assertFalse();
      expect(globMatch('*.png', 'a.png.exe')).assertFalse();
      expect(globMatch('', '')).assertTrue();
      expect(globMatch('', 'a')).assertFalse();
    });

    it('glob_regexCharsAreLiteral', 0, () => {
      // 正则元字符按字面量匹配（. + ( ) [ ] 等转义）
      expect(globMatch('a.b.png', 'a.b.png')).assertTrue();
      expect(globMatch('a.b.png', 'axb.png')).assertFalse();
      expect(globMatch('a+b.png', 'a+b.png')).assertTrue();
      expect(globMatch('a+b.png', 'aab.png')).assertFalse();
      expect(globMatch('shot(1).png', 'shot(1).png')).assertTrue();
      expect(globMatch('shot[1].png', 'shot[1].png')).assertTrue();
      expect(globMatch('a^b$c.png', 'a^b$c.png')).assertTrue();
    });

    it('globMatch_starAloneMatchesAll', 0, () => {
      // 单条 '*' 对任意名（含空名）恒 true——截图排除规则「单条 *=事实关停」语义载体
      expect(globMatch('*', 'Screenshot_1.png')).assertTrue();
      expect(globMatch('*', 'photo.jpg')).assertTrue();
      expect(globMatch('*', '')).assertTrue();
    });
  });
}
