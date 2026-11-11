import CoreGraphics
import Foundation
import ImageIO

/// 上游在「这道题没有对应截图」时会返回一张 100×60 的纯白 PNG（382 字节）。
/// 这类图片可以正常解码，但显示出来就是一块空白，看起来像图片没有加载出来。
/// 另外实测还存在 796×150 的全透明 PNG（同样显示为空白），因此：
/// - 小图（占位图尺寸量级）按「全白 / 全透明」精确判断；
/// - 大图只判断「是否全透明」，避免误删真实扫描件（真实数据里全白大图 0 张）。
enum ImagePayloadValidator {
    /// 只有总像素数不超过这个值的图片才做「全白」判断（占位图仅 6000 像素）。
    private static let placeholderPixelLimit = 60_000
    /// 大图透明度判定的采样上限，避免为了一张图解码整份像素。
    private static let transparencySampleDimension = 64

    /// 能否作为题目图片展示：必须可解码，且不是纯白 / 全透明的占位图。
    static func isUsable(_ data: Data) -> Bool {
        guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width > 0, image.height > 0 else { return false }
        let hasAlpha = alphaInfoHasAlpha(image.alphaInfo)
        if image.width * image.height <= placeholderPixelLimit {
            return !isBlank(image)
        }
        // 大图不做白色判断（真实扫描件可能整体偏白）；只拒绝完全透明的空图。
        guard hasAlpha else { return true }
        return !isFullyTransparent(image)
    }

    private static func alphaInfoHasAlpha(_ info: CGImageAlphaInfo) -> Bool {
        switch info {
        case .none, .noneSkipLast, .noneSkipFirst: return false
        default: return true
        }
    }

    /// 整张图都是空白（透明或白色）时返回 true。
    private static func isBlank(_ image: CGImage) -> Bool {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return true }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard draw(image, into: &pixels, width: width, height: height) else { return false }
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Int(pixels[index + 3])
            // 透明像素等同于空白。
            guard alpha > 0 else { continue }
            // CGContext 输出为预乘 alpha：还原直通色，避免「半透明白」被当成有内容。
            let red = min(255, Int(pixels[index]) * 255 / alpha)
            let green = min(255, Int(pixels[index + 1]) * 255 / alpha)
            let blue = min(255, Int(pixels[index + 2]) * 255 / alpha)
            if red < 250 || green < 250 || blue < 250 { return false }
        }
        return true
    }

    /// 全透明判定：降采样后所有采样点的 alpha 都必须是 0。
    private static func isFullyTransparent(_ image: CGImage) -> Bool {
        let width = min(image.width, transparencySampleDimension)
        let height = min(image.height, transparencySampleDimension)
        guard width > 0, height > 0 else { return true }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard draw(image, into: &pixels, width: width, height: height) else { return false }
        for index in stride(from: 3, to: pixels.count, by: 4) where pixels[index] > 0 { return false }
        return true
    }

    private static func draw(_ image: CGImage, into pixels: inout [UInt8], width: Int, height: Int) -> Bool {
        pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
    }
}