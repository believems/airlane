import AppKit

/// 状态栏底图：定稿 app 图标两块三角机翼的单色剪影模板图。轮廓坐标
/// 取自 design-assets/airlane-app-icon.svg（1024 画布）等比换算到 18pt
/// 画布；尾迹弧在菜单栏 16-18pt 尺度下不可读，不纳入剪影。
/// isTemplate=true：无角标态由系统随菜单栏明暗着色；带角标合成路径用
/// sourceAtTop 重着单色——纯单色剪影重着无损，角标分治（渲染键/外观
/// KVO）口径不变。
public enum StatusItemSilhouette {
    /// 画布边长（pt）：与状态栏角标合成画布（StatusItemBadge.imageSize）
    /// 同口径。
    public static let canvasSide: CGFloat = 18
    /// 位图烘焙倍率：菜单栏现役密度，自测无屏幕环境也保持确定性。
    private static let backingScale: CGFloat = 2

    /// 定稿机翼三角形顶点（NS 坐标，y 向上）。SVG 源坐标 y 向下且组变换
    /// translate(0 -20) 已并入，经 side/1024 等比换算与 y 翻转
    /// （nsY = side - (svgY - 20) * scale）：
    /// - 上翼 `M 872 152 L 128 584 L 441 700 Z`（鼻尖/左翼尖/翼谷）
    /// - 下翼 `M 872 152 L 463 716 L 596 888 Z`（鼻尖/翼根/尾尖）
    /// - 两翼共用鼻尖，间隙即定稿的透明折缝。
    ///
    /// - Parameter side: 目标画布边长；SelfTest 以 1024 回到 SVG 源坐标
    ///   校验保真，产品路径取 18。
    public static func wingPolygons(inCanvasSide side: CGFloat = canvasSide)
        -> (top: [CGPoint], bottom: [CGPoint]) {
        let scale = side / 1024
        func point(svgX: CGFloat, svgY: CGFloat) -> CGPoint {
            CGPoint(x: svgX * scale, y: side - (svgY - 20) * scale)
        }
        let top = [
            point(svgX: 872, svgY: 152),
            point(svgX: 128, svgY: 584),
            point(svgX: 441, svgY: 700)
        ]
        let bottom = [
            point(svgX: 872, svgY: 152),
            point(svgX: 463, svgY: 716),
            point(svgX: 596, svgY: 888)
        ]
        return (top, bottom)
    }

    /// 单色剪影模板图：黑底形状入 alpha 蒙版，烘焙 @2x 位图（36px），
    /// isTemplate=true。
    public static func templateImage() -> NSImage {
        let size = NSSize(width: canvasSide, height: canvasSide)
        let polygons = wingPolygons()
        let vectorImage = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setFill()
            for polygon in [polygons.top, polygons.bottom] {
                let path = NSBezierPath()
                path.move(to: polygon[0])
                for vertex in polygon.dropFirst() {
                    path.line(to: vertex)
                }
                path.close()
                path.fill()
            }
            return true
        }
        return bake(vectorImage: vectorImage, size: size)
    }

    /// 离屏烘焙 2x 位图（无窗口依赖）；位图 rep 创建失败时退回矢量图
    /// 像（视觉不变，仅绘制句柄按需重放）。
    private static func bake(vectorImage: NSImage, size: NSSize) -> NSImage {
        vectorImage.isTemplate = true
        let pixelsWide = Int(size.width * backingScale)
        let pixelsHigh = Int(size.height * backingScale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return vectorImage
        }
        rep.size = size
        let baked = NSImage(size: size)
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current = context
        vectorImage.draw(in: NSRect(origin: .zero, size: size))
        context?.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        baked.addRepresentation(rep)
        baked.isTemplate = true
        return baked
    }
}
