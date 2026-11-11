import XCTest
@testable import XiaoXian

private enum QuestionImageFixtures {
    static let base = "https://i3rx-registry.oss-cn-shanghai.aliyuncs.com"
    static let placeholder = TestImages.png(width: 100, height: 60, blank: true) ?? Data()
    static let stem = TestImages.png(width: 40, height: 30, blank: false) ?? Data()
    static let stemTwo = TestImages.png(width: 41, height: 30, blank: false) ?? Data()
    static let answer = TestImages.png(width: 60, height: 40, blank: false) ?? Data()
    static let answerTwo = TestImages.png(width: 61, height: 40, blank: false) ?? Data()
    static let solution = TestImages.png(width: 30, height: 30, blank: false) ?? Data()
    static let siblingSolution = TestImages.png(width: 31, height: 30, blank: false) ?? Data()
    static let solutionTwo = TestImages.png(width: 32, height: 30, blank: false) ?? Data()
    static let partialSolution = TestImages.png(width: 33, height: 30, blank: false) ?? Data()

    static let images: [String: Data] = [
        "placeholder.png": placeholder,
        "stem.png": stem,
        "stem-two.png": stemTwo,
        "answer.png": answer,
        "answer-two.png": answerTwo,
        "solution.png": solution,
        "sibling.png": siblingSolution,
        "solution-two.png": solutionTwo,
        "solution-partial.png": partialSolution,
        // "missing*.png" 故意不提供，模拟单张 / 全部失败。
    ]
}

final class SchoolContentClientImageTests: XCTestCase {
    private func makeClient(_ stub: AnyClass) -> SchoolContentClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [stub]
        return SchoolContentClient(baseURL: URL(string: "https://school.example")!,
                                   session: URLSession(configuration: configuration))
    }

    func testQuestionsDropBlankPlaceholderAndKeepSolutionKeysSeparate() async throws {
        let questions = try await makeClient(StandardQuestionStub.self).questions(answerUID: "answer", subjectID: 1, token: "fixture")
        XCTAssertEqual(questions.map(\.number), ["1.1", "1.2", "1.4"])

        let first = try XCTUnwrap(questions.first { $0.number == "1.1" })
        XCTAssertEqual(first.stemImages, [QuestionImageFixtures.stem], "100×60 纯白占位图应被丢弃")
        XCTAssertEqual(first.answerImages, [QuestionImageFixtures.answer])
        XCTAssertEqual(first.solutionImages, [QuestionImageFixtures.solution], "解析图按题号取，不能混入 1.2 的解析图")
        XCTAssertEqual(first.knowledge, ["一次函数"])
        XCTAssertEqual(first.score, 2)
        XCTAssertEqual(first.markingNote, "批阅得分 2 / 3")

        let second = try XCTUnwrap(questions.first { $0.number == "1.2" })
        XCTAssertEqual(second.stemImages, [QuestionImageFixtures.stemTwo], "wrongdetails 包成 {questions:[...]} 时也要能解析")
        XCTAssertEqual(second.answerImages, [QuestionImageFixtures.answerTwo], "对象形态资源（path 键）也要能解析")
        XCTAssertEqual(second.solutionImages, [QuestionImageFixtures.solutionTwo])

        let partial = try XCTUnwrap(questions.first { $0.number == "1.4" })
        XCTAssertEqual(partial.solutionImages, [QuestionImageFixtures.partialSolution], "单张解析图失败应容忍，其余图片保留")
    }

    func testAllSolutionImagesFailingFailsTheDownload() async throws {
        let client = makeClient(AllSolutionsFailStub.self)
        do {
            _ = try await client.questions(answerUID: "answer", subjectID: 1, token: "fixture")
            XCTFail("全部解析图失败时应抛出，让上层重新取签名后重试")
        } catch let error as SchoolAuthError {
            guard case .invalidResponse = error else { return XCTFail("错误类型不符：\(error)") }
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }

    func testExpiredEnvelopeFromDetailIsNotSwallowed() async throws {
        let client = makeClient(ExpiredDetailStub.self)
        do {
            _ = try await client.questions(answerUID: "answer", subjectID: 1, token: "fixture")
            XCTFail("会话过期不能被当成「返回无法识别的数据」")
        } catch SchoolAuthError.expired {
            // 期望：保留 .expired，DownloadPaperContent 才能刷新 token 重试。
        } catch {
            XCTFail("错误类型不符：\(error)")
        }
    }
}

private class QuestionStubBase: URLProtocol, @unchecked Sendable {
    class var questionListJSON: String { "" }
    class var detailJSON: [String: String] { [:] }
    class var imageData: [String: Data] { [:] }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let (status, data) = Self.payload(for: url)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    class func payload(for url: URL) -> (Int, Data) {
        if url.path == "/parentmobile/questionlist" {
            return (200, Data(questionListJSON.utf8))
        }
        if url.path == "/parentmobile/wrongdetails" {
            let number = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "question_number" }?.value ?? ""
            if let json = detailJSON[number] { return (200, Data(json.utf8)) }
            return (404, Data())
        }
        if let data = imageData[url.lastPathComponent] { return (200, data) }
        return (404, Data())
    }
}

private final class StandardQuestionStub: QuestionStubBase {
    override class var questionListJSON: String {
        #"{"questions":[{"question_number":"1.1"},{"question_number":"1.2"},{"question_number":"1.4"}],"wrong_questions":[{"question_number":"1.1","score":2}]}"#
    }

    override class var detailJSON: [String: String] {
        [
            "1.1": """
            {"question_number":"1.1","ques_name":"1.1","question_type":4003,"score":2,"full_mark":3,
             "knowledge":["一次函数"],
             "question_paths":["\(QuestionImageFixtures.base)/placeholder.png","\(QuestionImageFixtures.base)/stem.png"],
             "answer_paths":["\(QuestionImageFixtures.base)/answer.png"],
             "details":{"score":2,"full_marks":3},
             "solution_urls":{
               "1.1":[{"format":"png","url":"\(QuestionImageFixtures.base)/solution.png"},
                      {"format":"html","url":"\(QuestionImageFixtures.base)/solution.html"},
                      {"format":"docx","url":"\(QuestionImageFixtures.base)/solution.docx"}],
               "1.2":[{"format":"png","url":"\(QuestionImageFixtures.base)/sibling.png"}]}}
            """,
            "1.2": """
            {"errcode":0,"data":{"questions":[
              {"question_number":"1.2","ques_name":"1.2","score":1,"full_mark":1,
               "question_paths":["\(QuestionImageFixtures.base)/stem-two.png"],
               "answer_paths":[{"path":"\(QuestionImageFixtures.base)/answer-two.png"}],
               "solution_urls":{"1.2":[{"format":"png","url":"\(QuestionImageFixtures.base)/solution-two.png"}]}}]}}
            """,
            "1.4": """
            {"question_number":"1.4","ques_name":"1.4","score":1,"full_mark":2,
             "solution_urls":{"1.4":[{"format":"png","url":"\(QuestionImageFixtures.base)/solution-partial.png"},
                                      {"format":"png","url":"\(QuestionImageFixtures.base)/missing.png"}]}}
            """
        ]
    }

    override class var imageData: [String: Data] { QuestionImageFixtures.images }
}

private final class AllSolutionsFailStub: QuestionStubBase {
    override class var questionListJSON: String {
        #"{"questions":[{"question_number":"9.1"}],"wrong_questions":[]}"#
    }

    override class var detailJSON: [String: String] {
        ["9.1": """
        {"question_number":"9.1","ques_name":"9.1","score":1,"full_mark":2,
         "solution_urls":{"9.1":[{"format":"png","url":"\(QuestionImageFixtures.base)/missing.png"}]}}
        """]
    }

    override class var imageData: [String: Data] { [:] }
}

private final class ExpiredDetailStub: QuestionStubBase {
    override class var questionListJSON: String {
        #"{"questions":[{"question_number":"1.1"}],"wrong_questions":[]}"#
    }

    override class var detailJSON: [String: String] {
        ["1.1": #"{"errcode":100403,"data":null}"#]
    }

    override class var imageData: [String: Data] { [:] }
}