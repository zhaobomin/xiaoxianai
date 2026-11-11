import XCTest
@testable import XiaoXian

final class SchoolPaperClientTests: XCTestCase {
    func testDirectListAndDetailWithFractionalTimestamp() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PaperStub.self]
        let client = SchoolPaperClient(baseURL: URL(string: "https://school.example")!, session: URLSession(configuration: config))
        let list = try await client.papers(childID: "child", subjectID: 5, year: 2026, accessToken: "fixture")
        XCTAssertEqual(list.count, 1)
        XCTAssertNil(list[0].listScore)
        let detail = try await client.detail(list[0], childID: "child", year: 2026, accessToken: "fixture")
        XCTAssertEqual(detail.key, PaperKey(childID: "child", answerUID: "answer-1"))
        XCTAssertEqual(detail.rawScore, 72)
        XCTAssertEqual(detail.degreeScore, 64)
        XCTAssertEqual(detail.classRank, 18)
        XCTAssertEqual(detail.fullMarks, 100)
        XCTAssertEqual(detail.classMean, 65)
    }
}

private final class PaperStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let data: Data
        if request.url!.path.hasSuffix("singlestatus") {
            data = Data(#"{"papers":[{"paper_name":"化学期中","upload_time":"2026-11-06T05:03:53.453Z","answer_uid":"answer-1","subject_id":5}]}"#.utf8)
        } else {
            data = Data(#"{"test_info":{"paper_name":"化学期中","student_score":72,"degree_score":64,"class_rank":18,"grade_rank":320,"full_marks":100,"class_mean":65,"grade_mean":68,"degree":"良好"},"wrong_count":8}"#.utf8)
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
