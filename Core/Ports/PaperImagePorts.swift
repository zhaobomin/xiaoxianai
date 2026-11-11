import Foundation

/// Local page storage contract. Decoding, paths and file protection belong to the adapter.
protocol PaperImageStoring: Sendable {
    @discardableResult
    func save(_ data: Data, childID: String, answerUID: String, page: Int) throws -> URL
    func read(childID: String, answerUID: String, page: Int) throws -> Data?
    func pages(childID: String, answerUID: String) throws -> [Int]
    func clear(childID: String, answerUID: String) throws
    /// 清理同一份答卷下「没有提交成功」的旧版本目录（原卷版本 + 逐题图片版本）。
    func removeUncommittedVersions(childID: String, answerUID: String, keeping storageID: String?, keepingQuestions questionStorageID: String?) throws
}

enum ImageStoreError: Error { case invalid }
