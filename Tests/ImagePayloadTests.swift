import XCTest
@testable import XiaoXian

final class ImagePayloadTests: XCTestCase {
    func testBlankPlaceholderIsRejected() throws {
        let placeholder = try XCTUnwrap(TestImages.png(width: 100, height: 60, blank: true))
        XCTAssertFalse(ImagePayloadValidator.isUsable(placeholder),
                       "学校对缺失截图返回的 100×60 纯白 PNG 应被视为没有图片")
    }

    func testSmallQuestionCropsAreKept() throws {
        // 真实数据里存在 22×70 这类公式条，不能按尺寸误删。
        XCTAssertTrue(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.png(width: 22, height: 70, blank: false))))
        XCTAssertTrue(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.png(width: 100, height: 60, blank: false))))
        XCTAssertTrue(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.png(width: 263, height: 38, blank: false))))
    }

    func testLargeBlankScanIsKept() throws {
        // 大图只做「全透明」判定：真实扫描件可能整体偏白，不能按白色过滤。
        XCTAssertTrue(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.png(width: 900, height: 700, blank: true))))
    }

    func testLargeTransparentImageIsRejected() throws {
        // 真实数据里存在 796×150 的全透明 PNG（98913991 卷第 2.9.1 题题干）。
        XCTAssertFalse(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.transparentPNG(width: 796, height: 150))),
                       "大尺寸全透明图片同样应被视为没有图片")
        XCTAssertFalse(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.transparentPNG(width: 400, height: 300))))
    }

    func testSmallTransparentImageIsRejected() throws {
        XCTAssertFalse(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.transparentPNG(width: 100, height: 60))))
    }

    func testSemiTransparentWhiteIsRejected() throws {
        // 预乘 alpha 还原后仍是纯白，不能当成有内容。
        XCTAssertFalse(ImagePayloadValidator.isUsable(try XCTUnwrap(TestImages.whiteAlphaPNG(width: 100, height: 60, alpha: 0.4))))
    }

    func testLargeTransparentImageWithContentIsKept() throws {
        var contextImage = try XCTUnwrap(TestImages.png(width: 400, height: 300, blank: false))
        XCTAssertTrue(ImagePayloadValidator.isUsable(contextImage), "有内容的小图应保留")
        contextImage = try XCTUnwrap(TestImages.png(width: 900, height: 700, blank: false))
        XCTAssertTrue(ImagePayloadValidator.isUsable(contextImage), "有内容的大图应保留")
    }

    func testUndecodableDataIsRejected() {
        XCTAssertFalse(ImagePayloadValidator.isUsable(Data("not an image".utf8)))
        XCTAssertFalse(ImagePayloadValidator.isUsable(Data()))
    }
}