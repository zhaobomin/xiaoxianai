import Foundation

struct SchoolPaperClient: SchoolPaperFetching {
    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL = URL(string: "https://api2.xiaoxianai.cn")!, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func children(accessToken: String) async throws -> [SchoolChild] {
        let value: ChildrenResponse = try await get("/students/list/parent", token: accessToken)
        return value.studentData.map { SchoolChild(id: $0.uid, name: $0.name) }
    }

    func years(childID: String, accessToken: String) async throws -> [Int] {
        let value: YearsResponse = try await get("/parentmobile/schoolyears", query: ["student_uuid": childID], token: accessToken)
        return value.allYears.map(\.year).sorted(by: >)
    }

    func latest(childID: String, accessToken: String) async throws -> SchoolPaper? {
        let value: LatestResponse = try await get("/parentmobile/latest", query: ["student_uuid": childID], token: accessToken)
        guard let uid = value.answerUID, let subject = value.subjectID, let title = value.paperName else { return nil }
        return SchoolPaper(answerUID: uid, subjectID: subject, title: title,
                           uploadTime: value.updateTime ?? Date.distantPast, listScore: value.studentScore)
    }

    func papers(childID: String, subjectID: Int, year: Int, accessToken: String) async throws -> [SchoolPaper] {
        let value: PaperListResponse = try await get("/parentmobile/singlestatus", query: [
            "student_uuid": childID, "subject_id": String(subjectID), "year": String(year)
        ], token: accessToken)
        return value.papers.map { SchoolPaper(answerUID: $0.answerUID, subjectID: $0.subjectID,
            title: $0.paperName, uploadTime: $0.uploadTime, listScore: $0.score) }
    }

    func detail(_ paper: SchoolPaper, childID: String, year: Int, accessToken: String) async throws -> PaperSnapshot {
        let value: DetailResponse = try await get("/parentmobile/teststatus", query: [
            "answer_uid": paper.answerUID, "subject_id": String(paper.subjectID),
            "student_uuid": childID, "year": String(year)
        ], token: accessToken)
        return PaperSnapshot(key: PaperKey(childID: childID, answerUID: paper.answerUID), subjectID: paper.subjectID,
            title: value.testInfo.paperName, rawScore: value.testInfo.studentScore,
            degreeScore: value.testInfo.degreeScore, classRank: value.testInfo.classRank,
            gradeRank: value.testInfo.gradeRank, wrongCount: value.wrongCount, uploadTime: paper.uploadTime, fullMarks: value.testInfo.fullMarks, classMean: value.testInfo.classMean,
            gradeMean: value.testInfo.gradeMean, degree: value.testInfo.degree)
    }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:], token: String) async throws -> T {
        var parts = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: parts.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request) }
        catch { throw SchoolAuthError.transport }
        guard let http = response as? HTTPURLResponse else { throw SchoolAuthError.invalidResponse }
        if http.statusCode == 401 { throw SchoolAuthError.expired }
        guard (200..<300).contains(http.statusCode) else { throw SchoolAuthError.rejected("成绩接口暂不可用（HTTP \(http.statusCode)）。") }
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = object["errcode"] as? Int, code == 100403 || code == 100404 { throw SchoolAuthError.expired }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: value) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid timestamp"))
        }
        if let envelope = try? decoder.decode(PaperEnvelope<T>.self, from: data) {
            if let code = envelope.errcode, code != 0 { throw SchoolAuthError.rejected("学校成绩接口返回错误。") }
            if let content = envelope.data { return content }
        }
        do { return try decoder.decode(T.self, from: data) }
        catch { throw SchoolAuthError.invalidResponse }
    }
}

private struct PaperEnvelope<T: Decodable>: Decodable {
    let errcode: Int?
    let data: T?
}
private struct ChildrenResponse: Decodable {
    let studentData: [Student]
    struct Student: Decodable { let uid: String; let name: String }
    enum CodingKeys: String, CodingKey { case studentData = "student_data" }
}
private struct YearsResponse: Decodable {
    let allYears: [Year]
    struct Year: Decodable { let year: Int }
    enum CodingKeys: String, CodingKey { case allYears = "all_years" }
}
private struct LatestResponse: Decodable {
    let answerUID: String?
    let subjectID: Int?
    let paperName: String?
    let updateTime: Date?
    let studentScore: Decimal?
    enum CodingKeys: String, CodingKey {
        case answerUID = "answer_uid", subjectID = "subject_id", paperName = "paper_name"
        case updateTime = "update_time", studentScore = "student_score"
    }
}
private struct PaperListResponse: Decodable {
    let papers: [ListedPaper]
    struct ListedPaper: Decodable {
        let answerUID: String; let subjectID: Int; let paperName: String; let uploadTime: Date; let score: Decimal?
        enum CodingKeys: String, CodingKey {
            case answerUID = "answer_uid", subjectID = "subject_id", paperName = "paper_name"
            case uploadTime = "upload_time", score
        }
    }
}
private struct DetailResponse: Decodable {
    let testInfo: Info
    let wrongCount: Int?
    struct Info: Decodable {
        let paperName: String; let studentScore: Decimal?; let degreeScore: Decimal?
        let classRank: Int?; let gradeRank: Int?
        let fullMarks: Decimal?; let classMean: Decimal?; let gradeMean: Decimal?; let degree: String?
        enum CodingKeys: String, CodingKey {
            case paperName = "paper_name", studentScore = "student_score", degreeScore = "degree_score"
            case classRank = "class_rank", gradeRank = "grade_rank"
            case fullMarks = "full_marks", classMean = "class_mean", gradeMean = "grade_mean", degree
        }
    }
    enum CodingKeys: String, CodingKey { case testInfo = "test_info", wrongCount = "wrong_count" }
}
