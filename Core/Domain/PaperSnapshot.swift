import Foundation

struct PaperKey: Hashable, Codable, Sendable {
    let childID: String
    let answerUID: String
}

struct PaperSnapshot: Equatable, Codable, Sendable {
    let key: PaperKey
    let subjectID: Int
    let title: String
    let rawScore: Decimal?
    let degreeScore: Decimal?
    let classRank: Int?
    let gradeRank: Int?
    let wrongCount: Int?
    var fullMarks: Decimal? = nil
    var classMean: Decimal? = nil
    var gradeMean: Decimal? = nil
    var degree: String? = nil
    var uploadTime: Date? = nil

    func hasSameResult(as other: PaperSnapshot) -> Bool {
        key == other.key && subjectID == other.subjectID && title == other.title &&
        rawScore == other.rawScore && degreeScore == other.degreeScore &&
        classRank == other.classRank && gradeRank == other.gradeRank && wrongCount == other.wrongCount && fullMarks == other.fullMarks && classMean == other.classMean && gradeMean == other.gradeMean && degree == other.degree
    }

    private enum CodingKeys: String, CodingKey {
        case key, subjectID, title, rawScore, degreeScore, classRank, gradeRank, wrongCount, uploadTime, fullMarks, classMean, gradeMean, degree
    }

    init(key: PaperKey, subjectID: Int, title: String, rawScore: Decimal?, degreeScore: Decimal?,
         classRank: Int?, gradeRank: Int?, wrongCount: Int?, uploadTime: Date? = nil, fullMarks: Decimal? = nil, classMean: Decimal? = nil, gradeMean: Decimal? = nil, degree: String? = nil) {
        self.key = key; self.subjectID = subjectID; self.title = title
        self.rawScore = rawScore; self.degreeScore = degreeScore
        self.classRank = classRank; self.gradeRank = gradeRank; self.wrongCount = wrongCount
        self.fullMarks = fullMarks; self.classMean = classMean; self.gradeMean = gradeMean; self.degree = degree
        self.uploadTime = uploadTime
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(key: try values.decode(PaperKey.self, forKey: .key),
                  subjectID: try values.decode(Int.self, forKey: .subjectID),
                  title: try values.decode(String.self, forKey: .title),
                  rawScore: try values.decodeIfPresent(Decimal.self, forKey: .rawScore),
                  degreeScore: try values.decodeIfPresent(Decimal.self, forKey: .degreeScore),
                  classRank: try values.decodeIfPresent(Int.self, forKey: .classRank),
                  gradeRank: try values.decodeIfPresent(Int.self, forKey: .gradeRank),
                  wrongCount: try values.decodeIfPresent(Int.self, forKey: .wrongCount),
                  uploadTime: try values.decodeIfPresent(Date.self, forKey: .uploadTime),
                  fullMarks: try values.decodeIfPresent(Decimal.self, forKey: .fullMarks),
                  classMean: try values.decodeIfPresent(Decimal.self, forKey: .classMean),
                  gradeMean: try values.decodeIfPresent(Decimal.self, forKey: .gradeMean),
                  degree: try values.decodeIfPresent(String.self, forKey: .degree))
    }
}

struct PaperMergeResult: Sendable {
    let inserted: [PaperKey]
    let revised: [PaperKey]
    let unchanged: [PaperKey]
}

// Pure reconciliation. The repository must commit the returned map in a transaction.
struct PaperReconciler {
    func merge(_ incoming: [PaperSnapshot], into stored: inout [PaperKey: PaperSnapshot]) -> PaperMergeResult {
        var inserted: [PaperKey] = []
        var revised: [PaperKey] = []
        var unchanged: [PaperKey] = []
        for paper in incoming {
            if let prior = stored[paper.key] {
                if prior == paper { unchanged.append(paper.key) }
                else { stored[paper.key] = paper; revised.append(paper.key) }
            } else {
                stored[paper.key] = paper
                inserted.append(paper.key)
            }
        }
        return PaperMergeResult(inserted: inserted, revised: revised, unchanged: unchanged)
    }
}
