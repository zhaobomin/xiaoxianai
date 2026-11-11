import CoreGraphics
import Foundation
import ImageIO

/// 测试用图片构造器：不依赖 UIKit 渲染，可在任意线程生成确定性的 PNG 字节。
enum TestImages {
    /// - Parameters:
    ///   - blank: true 时生成纯白图片（模拟学校对缺失截图返回的 100×60 占位图）；
    ///            false 时在左上角画一块深色，模拟真实的题目截图。
    static func png(width: Int, height: Int, blank: Bool) -> Data? {
        render(width: width, height: height, alphaInfo: .premultipliedLast) { context in
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if !blank {
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: max(1, width / 2), height: max(1, height / 2)))
            }
        }
    }

    /// 全透明 PNG（模拟学校对缺失截图返回的透明空图）。
    static func transparentPNG(width: Int, height: Int) -> Data? {
        render(width: width, height: height, alphaInfo: .premultipliedLast) { _ in }
    }

    /// 半透明白色 PNG（验证「半透明白」不会被当成有内容）。
    static func whiteAlphaPNG(width: Int, height: Int, alpha: CGFloat) -> Data? {
        render(width: width, height: height, alphaInfo: .premultipliedLast) { context in
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// 1×1 的有效 PNG，用于只需「能解码」的存储/迁移类测试。
    static let tinyPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/BvsAAAAASUVORK5CYII=")!

    private static func render(width: Int, height: Int, alphaInfo: CGImageAlphaInfo,
                               draw: (CGContext) -> Void) -> Data? {
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: alphaInfo.rawValue) else { return nil }
        draw(context)
        guard let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}