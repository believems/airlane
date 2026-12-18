import AppKit
import Testing
@testable import AirLane

/// 设置窗外观深浅判别回归矩阵：matchesDarkAppearance 采用 canonical
/// 主族 bestMatch（darkAqua 对照 aqua）加外观名含 "Dark" 的 fallback
/// 两段判别——两段合计须覆盖全部深色变体（标准 darkAqua、vibrantDark、
/// accessibility/highContrast/increaseContrast 系深色变体与 legacy 名），
/// 且不误伤任何浅色族名。判别漏掉任何深色名会致深色下次级文本绘黑、
/// 窗底材质误选，本矩阵把名字与深浅的映射钉死。
///
/// 变体名按 AppKit 原始常量名构造（多数变体无 Swift 静态成员），参数
/// 列表按运行系统可构造性过滤——判别矩阵断言的是名字与深浅的映射，
/// 名字本身在不同系统版本的可用性不是被测断言。
@Suite
struct NSAppearanceDarkMatrixTests {

    private static let darkFamilyRawNames = [
        "NSAppearanceNameDarkAqua",
        "NSAppearanceNameVibrantDark",
        "NSAppearanceNameAccessibilityDarkAqua",
        "NSAppearanceNameAccessibilityVibrantDark",
        "NSAppearanceNameAccessibilityHighContrastDarkAqua",
        "NSAppearanceNameHighContrastDarkAqua",
        "NSAppearanceNameIncreaseContrastDarkAqua",
        "NSAppearanceNameAccessibilityHighContrastVibrantDark",
        "NSAppearanceNameHighContrastVibrantDark",
        "NSAppearanceNameIncreaseContrastVibrantDark",
        "NSAppearanceNameDark",
    ]

    private static let lightFamilyRawNames = [
        "NSAppearanceNameAqua",
        "NSAppearanceNameVibrantLight",
        "NSAppearanceNameAccessibilityAqua",
        "NSAppearanceNameAccessibilityVibrantLight",
        "NSAppearanceNameAccessibilityHighContrastAqua",
        "NSAppearanceNameHighContrastAqua",
        "NSAppearanceNameIncreaseContrastAqua",
        "NSAppearanceNameAccessibilityHighContrastVibrantLight",
        "NSAppearanceNameHighContrastVibrantLight",
        "NSAppearanceNameIncreaseContrastVibrantLight",
        "NSAppearanceNameLightContent",
    ]

    private static let constructibleDarkNames: [String] =
        darkFamilyRawNames.filter { NSAppearance(named: NSAppearance.Name($0)) != nil }

    private static let constructibleLightNames: [String] =
        lightFamilyRawNames.filter { NSAppearance(named: NSAppearance.Name($0)) != nil }

    @Test(arguments: constructibleDarkNames)
    func darkFamilyVariantsMatchDark(rawName: String) {
        guard let appearance = NSAppearance(named: NSAppearance.Name(rawName)) else {
            Issue.record("\(rawName) 构造失败")
            return
        }
        #expect(
            appearance.matchesDarkAppearance,
            "\(rawName) 须判深：深色变体漏判会把次级文本绘成黑调并误选浅色窗底材质"
        )
    }

    @Test(arguments: constructibleLightNames)
    func lightFamilyVariantsMatchLight(rawName: String) {
        guard let appearance = NSAppearance(named: NSAppearance.Name(rawName)) else {
            Issue.record("\(rawName) 构造失败")
            return
        }
        #expect(
            !appearance.matchesDarkAppearance,
            "\(rawName) 须判浅：浅色族误判深会把次级文本绘成白调并误选深色窗底材质"
        )
    }
}
