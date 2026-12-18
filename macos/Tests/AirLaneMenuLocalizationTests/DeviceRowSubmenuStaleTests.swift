import AirLaneConsoleSupport
import AppKit
import Foundation
import Testing
@testable import AirLane

/// 设备行子菜单 stale 判定（deviceRowSubmenuIsCurrent 纯函数）的判定矩
/// 阵回归：收藏项题按收藏态、切换选择首项图标按勾选态、忘记设备项题
/// 按当前语言——三项全齐即当前态（无需重建子菜单）。忘记设备的缺席语
/// 义：canForget=false 的子菜单本无忘记设备项（DeviceRowSubmenuAction
/// plan 项序约束），「缺席」即「当前态」——不可忘记行在等价刷新下短
/// 路，不换子菜单对象；canForget=true 时该项必须在，缺席即 stale。
/// 期望文案由入参显式传入，判定与语言全局态零耦合，无需控制语言键。
@MainActor
@Suite
final class DeviceRowSubmenuStaleTests {

    /// 构造产物形态对齐 `makeDeviceRowSubmenu` 的现存子菜单：切换选择
    /// 首项（图标走 ActionMenuItemView，勾选态 checkmark/circle）、收藏
    /// 项、可选忘记设备项。
    private func makeSubmenu(
        favoriteTitle: String,
        selectionSymbolName: String,
        forgetTitle: String?
    ) -> NSMenu {
        let submenu = NSMenu()
        let selectionItem = NSMenuItem(
            title: "Pixel 8",
            action: #selector(AppDelegate.toggleDeviceGroupSelectionFromMenu(_:)),
            keyEquivalent: ""
        )
        selectionItem.view = ActionMenuItemView(
            title: "Pixel 8",
            symbolName: selectionSymbolName
        )
        submenu.addItem(selectionItem)
        let favoriteItem = NSMenuItem(
            title: favoriteTitle,
            action: #selector(AppDelegate.toggleFavoriteDeviceGroupFromMenu(_:)),
            keyEquivalent: ""
        )
        favoriteItem.view = ActionMenuItemView(
            title: favoriteTitle,
            symbolName: "star"
        )
        submenu.addItem(favoriteItem)
        if let forgetTitle {
            let forgetItem = NSMenuItem(
                title: forgetTitle,
                action: #selector(AppDelegate.forgetDeviceFromMenu(_:)),
                keyEquivalent: ""
            )
            forgetItem.view = ActionMenuItemView(
                title: forgetTitle,
                symbolName: "xmark.circle.fill"
            )
            submenu.addItem(forgetItem)
        }
        return submenu
    }

    private func isCurrent(
        _ submenu: NSMenu,
        isFavorite: Bool,
        isSelected: Bool,
        canForget: Bool,
        expectedFavoriteTitle: String,
        expectedForgetTitle: String
    ) -> Bool {
        AppDelegate.deviceRowSubmenuIsCurrent(
            submenu,
            isFavorite: isFavorite,
            isSelected: isSelected,
            canForget: canForget,
            expectedFavoriteTitle: expectedFavoriteTitle,
            expectedForgetTitle: expectedForgetTitle
        )
    }

    /// 不可忘记行等价刷新短路（核心回归断言）：canForget=false 的子菜
    /// 单无忘记设备项，「缺席」即当前态——三项判定全齐，无需重建。
    @Test func equivalentRefreshWithoutForgetSupportIsCurrent() {
        let submenu = makeSubmenu(
            favoriteTitle: "Favorite",
            selectionSymbolName: "circle",
            forgetTitle: nil
        )
        #expect(isCurrent(
            submenu,
            isFavorite: false,
            isSelected: false,
            canForget: false,
            expectedFavoriteTitle: "Favorite",
            expectedForgetTitle: "Forget device"
        ))
    }

    /// 全项齐备的等价刷新短路：收藏题、勾选图标、忘记题全部与行态和
    /// 当前语言一致时判定为当前态。
    @Test func fullyAlignedSubmenuIsCurrent() {
        let submenu = makeSubmenu(
            favoriteTitle: "Unfavorite",
            selectionSymbolName: "checkmark",
            forgetTitle: "Forget device"
        )
        #expect(isCurrent(
            submenu,
            isFavorite: true,
            isSelected: true,
            canForget: true,
            expectedFavoriteTitle: "Unfavorite",
            expectedForgetTitle: "Forget device"
        ))
    }

    /// 忘记设备项题非当前语言（语言代次翻转后未重建）即 stale。
    @Test func forgetTitleInStaleLanguageNeedsRebuild() {
        let submenu = makeSubmenu(
            favoriteTitle: "Unfavorite",
            selectionSymbolName: "circle",
            forgetTitle: "忘记设备"
        )
        #expect(!isCurrent(
            submenu,
            isFavorite: true,
            isSelected: false,
            canForget: true,
            expectedFavoriteTitle: "Unfavorite",
            expectedForgetTitle: "Forget device"
        ))
    }

    /// 收藏项题与收藏态错位（收藏态翻转后未重建）即 stale。
    @Test func favoriteTitleMismatchNeedsRebuild() {
        let submenu = makeSubmenu(
            favoriteTitle: "Unfavorite",
            selectionSymbolName: "circle",
            forgetTitle: "Forget device"
        )
        #expect(!isCurrent(
            submenu,
            isFavorite: false,
            isSelected: false,
            canForget: true,
            expectedFavoriteTitle: "Favorite",
            expectedForgetTitle: "Forget device"
        ))
    }

    /// 切换选择首项图标与勾选态错位（勾选翻转后未重建）即 stale。
    @Test func selectionSymbolMismatchNeedsRebuild() {
        let submenu = makeSubmenu(
            favoriteTitle: "Favorite",
            selectionSymbolName: "circle",
            forgetTitle: "Forget device"
        )
        #expect(!isCurrent(
            submenu,
            isFavorite: false,
            isSelected: true,
            canForget: true,
            expectedFavoriteTitle: "Favorite",
            expectedForgetTitle: "Forget device"
        ))
    }

    /// canForget=true 的行忘记设备项必须在场：子菜单项缺席即 stale
    /// （重建后按 plan 补齐）。
    @Test func missingForgetItemWhenForgettableNeedsRebuild() {
        let submenu = makeSubmenu(
            favoriteTitle: "Favorite",
            selectionSymbolName: "circle",
            forgetTitle: nil
        )
        #expect(!isCurrent(
            submenu,
            isFavorite: false,
            isSelected: false,
            canForget: true,
            expectedFavoriteTitle: "Favorite",
            expectedForgetTitle: "Forget device"
        ))
    }
}
