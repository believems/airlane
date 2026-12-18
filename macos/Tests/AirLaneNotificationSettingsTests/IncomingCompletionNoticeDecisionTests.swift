import AirLaneRuntimeCore
import Foundation
import Testing
@testable import AirLane

/// 接收会话完成通知的形态决策回归（方向 B＝m3b 决策记录 #14，BOSS
/// 2026-12-13 拍板）：混带/全判据剪贴板文本会话的写回补通知与通用
/// 完成面落盘计数口径。四态（纯普通/混文本/混图片/全判据）+既有单
/// 文件两形态+防御态全覆盖。决策失守的形态：混带漏发剪贴板单发（写
/// 回静默回归）、通用面计数回退全量 fileCount（误导计数回归）、零落
/// 盘误发「N 项」通知（全判据会话误导回归）。协议与 Web 两路消费同
/// 一决策，单源失守双路同殃。
@Suite
final class IncomingCompletionNoticeDecisionTests {

    // MARK: - 四态（Mac 侧通知与计数口径）

    @Test
    func plainSessionPresentsFilesNoticeOnly() {
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false,
            hasClipboardImage: false,
            savedFileCount: 3
        )
        #expect(
            decision.clipboardNotice == nil,
            "纯普通会话无剪贴板写回，不发专用单发"
        )
        #expect(
            decision.filesNoticeCount == 3,
            "纯普通会话零剪贴板项，通用面计数=落盘数（与全量同值）"
        )
    }

    @Test
    func mixedTextSessionPresentsClipboardNoticeAndFilesNotice() {
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true,
            hasClipboardImage: false,
            savedFileCount: 2
        )
        #expect(
            decision.clipboardNotice == .text,
            "混带文本会话须发剪贴板专用单发（方向 B 补通知，写回不再静默）"
        )
        #expect(
            decision.filesNoticeCount == 2,
            "混带会话通用面计数=落盘数（剔除剪贴板写回项）"
        )
    }

    @Test
    func mixedImageSessionFallsBackToPlainFilesNotice() {
        // Mac 多文件图片走普通落盘不写回（图片短路带整会话单文件约
        // 束），混图片会话与纯普通同形态。
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false,
            hasClipboardImage: false,
            savedFileCount: 4
        )
        #expect(
            decision.clipboardNotice == nil,
            "多文件图片落盘不写回，无剪贴板单发"
        )
        #expect(
            decision.filesNoticeCount == 4,
            "多文件图片全落盘，通用面计数=全量"
        )
    }

    @Test
    func allClipboardTextSessionSuppressesFilesNotice() {
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true,
            hasClipboardImage: false,
            savedFileCount: 0
        )
        #expect(
            decision.clipboardNotice == .text,
            "全判据会话剪贴板专用单发承载（与单文件形态同口径）"
        )
        #expect(
            decision.filesNoticeCount == nil,
            "零落盘会话抑制通用完成面（不发「N 项」误导通知）"
        )
    }

    // MARK: - 计数槽随输入变（防恒真）

    @Test
    func filesNoticeCountTracksSavedFileCountInput() {
        let twoFiles = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true, hasClipboardImage: false, savedFileCount: 2
        )
        let fiveFiles = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true, hasClipboardImage: false, savedFileCount: 5
        )
        #expect(
            twoFiles != fiveFiles,
            "落盘数不同则决策不同（计数槽恒值即决策未消费输入）"
        )
        #expect(
            twoFiles.filesNoticeCount == 2 && fiveFiles.filesNoticeCount == 5,
            "通用面计数槽须逐值落位输入的落盘数"
        )
    }

    @Test
    func clipboardNoticeTracksClipboardHitInputs() {
        let plain = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false, hasClipboardImage: false, savedFileCount: 2
        )
        let mixedText = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true, hasClipboardImage: false, savedFileCount: 2
        )
        #expect(
            plain.clipboardNotice == nil && mixedText.clipboardNotice == .text,
            "剪贴板命中信号翻转须改变单发形态（信号未被消费即恒真）"
        )
        #expect(
            plain != mixedText,
            "同落盘数下剪贴板命中有无须产生不同决策"
        )
    }

    // MARK: - 既有单文件两形态（口径不变锚定）

    @Test
    func singleFileTextSessionMatchesClipboardOnly() {
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true,
            hasClipboardImage: false,
            savedFileCount: 0
        )
        #expect(
            decision.clipboardNotice == .text && decision.filesNoticeCount == nil,
            "单文件纯文本会话只发剪贴板单发（与全判据会话同口径）"
        )
    }

    @Test
    func singleFileImageSessionPresentsImageNoticeOnly() {
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false,
            hasClipboardImage: true,
            savedFileCount: 0
        )
        #expect(
            decision.clipboardNotice == .image,
            "单文件纯图片会话发图片形态专用单发"
        )
        #expect(
            decision.filesNoticeCount == nil,
            "图片短路零落盘，通用面抑制"
        )
    }

    // MARK: - 控制台去向口径（与剪贴板单发同源判据，方向 B 同族一致）

    @Test
    func consoleDetailMarksClipboardWhenClipboardWriteBackHappens() {
        let mixedText = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true, hasClipboardImage: false, savedFileCount: 2
        )
        #expect(
            mixedText.consoleActivityDetail == .writtenToClipboard,
            "混带文本会话控制台去向记剪贴板（有写回即剪贴板口径，不再记落盘）"
        )
        let allClipboardText = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true, hasClipboardImage: false, savedFileCount: 0
        )
        #expect(
            allClipboardText.consoleActivityDetail == .writtenToClipboard,
            "全判据会话零落盘纯写回，控制台去向记剪贴板（与单文件形态同口径）"
        )
        let singleFileImage = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false, hasClipboardImage: true, savedFileCount: 0
        )
        #expect(
            singleFileImage.consoleActivityDetail == .writtenToClipboard,
            "单文件图片剪贴板会话控制台去向记剪贴板"
        )
    }

    @Test
    func consoleDetailKeepsDownloadsWithoutClipboardWriteBack() {
        let plain = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false, hasClipboardImage: false, savedFileCount: 3
        )
        #expect(
            plain.consoleActivityDetail == .savedToDownloads,
            "纯普通会话控制台去向维持落盘口径"
        )
        let mixedImage = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false, hasClipboardImage: false, savedFileCount: 4
        )
        #expect(
            mixedImage.consoleActivityDetail == .savedToDownloads,
            "多文件图片落盘不写回（Mac 侧），控制台去向维持落盘口径"
        )
    }

    @Test
    func consoleDetailFlipsWithClipboardHitSignal() {
        // 防恒真：命中信号翻转改变去向口径——与通知单发同源翻转，
        // 口径恒值即决策未消费命中信号。
        let plain = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false, hasClipboardImage: false, savedFileCount: 2
        )
        let mixedText = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true, hasClipboardImage: false, savedFileCount: 2
        )
        #expect(
            plain.consoleActivityDetail == .savedToDownloads
                && mixedText.consoleActivityDetail == .writtenToClipboard,
            "同落盘数下剪贴板命中有无须产生不同去向口径"
        )
    }

    // MARK: - 防御态（信号互斥假设的穷尽锚定）

    @Test
    func imageNoticeWinsWhenBothClipboardSignalsPresent() {
        // 文本与图片暂存位置位来源互斥（单文件会话形态唯一），同真属
        // 不可达输入——图片优先与完成通知分派既有形态序一致，锚定防
        // 未来判定放宽时行为漂移。
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: true,
            hasClipboardImage: true,
            savedFileCount: 0
        )
        #expect(
            decision.clipboardNotice == .image,
            "双信号同真（不可达防御）时图片形态优先"
        )
    }

    @Test
    func zeroSavedCountWithoutClipboardNoticesSuppressesEverything() {
        // 零落盘且无剪贴板命中＝完成载荷与暂存位双空的异常会话——全
        // 抑制锚定（不发零项误导通知）。
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false,
            hasClipboardImage: false,
            savedFileCount: 0
        )
        #expect(
            decision.clipboardNotice == nil && decision.filesNoticeCount == nil,
            "零落盘且无剪贴板命中（不可达防御）时全抑制"
        )
    }

    @Test
    func imageNoticeWithSavedCountKeepsBothNotices() {
        // 图片短路带整会话单文件约束，命中即零落盘——图片+落盘并存
        // 属不可达输入；锚定双通知并发（行为完备，未来判定放宽不静默
        // 丢通知）。
        let decision = IncomingCompletionNoticeDecision.resolve(
            hasClipboardText: false,
            hasClipboardImage: true,
            savedFileCount: 2
        )
        #expect(
            decision.clipboardNotice == .image && decision.filesNoticeCount == 2,
            "图片命中并存落盘（不可达防御）时双通知并发"
        )
    }
}
