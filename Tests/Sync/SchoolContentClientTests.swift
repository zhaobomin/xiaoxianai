import XCTest
@testable import XiaoXian

final class SchoolContentClientTests: XCTestCase {
    func testQuestionAndPageMappingFromSampleShape() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ContentStub.self]
        let client = SchoolContentClient(baseURL: URL(string: "https://school.example")!,
                                         session: URLSession(configuration: configuration))
        let wrong = try await client.wrongQuestions(answerUID: "answer", subjectID: 1, token: "fixture")
        XCTAssertEqual(wrong.map(\.number), ["2.3"])
        let pages = try await client.pageSources(answerUID: "answer", token: "fixture")
        XCTAssertEqual(pages.map(\.number), [1, 2])
    }
}

private final class ContentStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let data = request.url!.path.hasSuffix("questionlist")
        ? Data(#"{"wrong_questions":[{"question_number":"2.3","score":2},{"question_number":"2.3","score":2}]}"#.utf8)
        : Data(#"{"pages":[{"page":2,"signed_url":"https://i3rx-registry.oss-cn-shanghai.aliyuncs.com/2"},{"page":1,"signed_url":"https://i3rx-registry.oss-cn-shanghai.aliyuncs.com/1"}]}"#.utf8)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
