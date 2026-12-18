import Cocoa
import AirLaneAutomationSupport

@MainActor
class ClipboardService {
    private var timer: Timer?
    private var lastChangeCount: Int
    private let pasteboard = NSPasteboard.general
    private var suppressedChangeCounts: [Int] = []
    private var deliveryGate = RecentDeliveryGate(duplicateWindow: 2, capacity: 32)
    private(set) var listensForText = false
    private(set) var listensForImages = false
    var onNewContent: ((String) -> Void)?
    var onNewImage: ((Data) -> Void)?
    
    init() {
        self.lastChangeCount = pasteboard.changeCount
    }
    
    var isRunning: Bool { timer != nil }

    func start(listenForText: Bool, listenForImages: Bool) {
        stop()
        listensForText = listenForText
        listensForImages = listenForImages
        lastChangeCount = pasteboard.changeCount
        guard listenForText || listenForImages else { return }

        let t = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPasteboard()
            }
        }
        t.tolerance = 1.5
        timer = t
    }
    
    func stop() {
        timer?.invalidate()
        timer = nil
        listensForText = false
        listensForImages = false
    }
    
    private func checkPasteboard() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        if suppressedChangeCounts.contains(changeCount) {
            suppressedChangeCounts.removeAll { $0 == changeCount }
            return
        }

        if listensForImages,
           let tiffData = pasteboard.data(forType: .tiff),
               let bitmap = NSBitmapImageRep(data: tiffData),
               let pngData = bitmap.representation(using: .png, properties: [:]) {
                let signature = "image:\(pngData.hashValue):\(pngData.count)"
                guard shouldDeliver(signature) else { return }
                onNewImage?(pngData)
                return
        }

        if listensForText,
           let str = pasteboard.string(forType: .string),
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let signature = "text:\(str.hashValue):\(str.utf8.count)"
            guard shouldDeliver(signature) else { return }
            onNewContent?(str)
        }
    }
    
    // Helper to set clipboard content (when receiving)
    func setContent(_ content: String) {
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(content, forType: .string)
        recordWriteBack()
    }

    /// 图片写回（接收侧）：clearContents + setData(png, .png)，写后
    /// changeCount 进抑制队列——抑制机制与文本共用。非 PNG 字节
    /// （gif/bmp/jpeg 等官方兼容负载）先经 NSImage 通用解码重编码为
    /// PNG 再写板（I4 裁定：与 png 路径同构，.png 槽只写 PNG 语义）；
    /// 解码失败不写板（剪贴板保持原样，如实失败优于语义错乱）。
    func setContent(_ imageData: Data) {
        guard !imageData.isEmpty else { return }
        guard let pngData = pngEncodedImageData(imageData) else { return }
        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        recordWriteBack()
    }

    /// 写回后把 changeCount 记入抑制队列（容量 8 截断）并同步水位，
    /// 使监听循环对本机写回零再触发。
    private func recordWriteBack() {
        let changeCount = pasteboard.changeCount
        suppressedChangeCounts.append(changeCount)
        if suppressedChangeCounts.count > 8 {
            suppressedChangeCounts.removeFirst(suppressedChangeCounts.count - 8)
        }
        lastChangeCount = changeCount
    }

    /// 写板前统一为 PNG：PNG 魔数（89 50 4E 47）直接放行；其余格式
    /// 经 NSImage 通用解码后重编码 PNG（模块内部实现细节，不入宪）。
    /// 解码失败返回 nil——调用方跳过写板并保持剪贴板原样。
    private func pngEncodedImageData(_ data: Data) -> Data? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return data }
        guard let image = NSImage(data: data),
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData) else {
            print("⚠️ 剪贴板图片写回跳过：非 PNG 负载解码失败 (\(data.count) bytes)")
            return nil
        }
        return bitmap.representation(using: .png, properties: [:])
    }

    private func shouldDeliver(_ signature: String) -> Bool {
        deliveryGate.shouldDeliver(signature)
    }

    /// 读取当前剪贴板图片并统一为 PNG：优先取 .png 原生数据，无则取
    /// .tiff 经位图转码（与监听路径的 TIFF→PNG 转码同款）。手动发送
    /// 入口的图片路径消费；监听路径保持既有 .tiff 探测零改动。
    func readCurrentImagePNGData() -> Data? {
        if let pngData = pasteboard.data(forType: .png) {
            return pngData
        }
        guard let tiffData = pasteboard.data(forType: .tiff),
              let bitmap = NSBitmapImageRep(data: tiffData) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
