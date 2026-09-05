import Foundation

/// Voice calibration: the user reads a known script (a phonetically rich
/// passage plus their vocabulary terms). Comparing what was said to what the
/// engine heard yields (a) a recognition-accuracy score and (b) the exact
/// way each vocabulary term gets misheard — which becomes a correction rule.
///
/// Note: this does NOT retrain the speech model (Whisper/SpeechAnalyzer are
/// fixed); it teaches Whispy how to repair this speaker's specific errors.
enum Calibration {

    /// Original passage covering a broad spread of English sounds.
    static let passage = """
    The quick gray fox judged the bright yellow zebra while thunder rolled over the church. \
    She measured five thick books, then asked whether the jolly captain would bring oysters, \
    cheese, and vanilla ice cream for the picnic. Please pause, breathe, and speak clearly.
    """

    /// Terms per calibration run (keeps the reading short).
    static let maxTerms = 20

    /// Builds the script the user reads: passage, then numbered term lines.
    static func script(terms: [String]) -> String {
        var lines = [passage, ""]
        for (index, term) in terms.prefix(maxTerms).enumerated() {
            lines.append("Number \(index + 1): \(term).")
        }
        return lines.joined(separator: "\n")
    }

    struct TermResult: Identifiable {
        let id = UUID()
        let term: String
        let heard: String          // "" if the line was not found in the transcript

        /// True only when the vocabulary matcher can't already repair what
        /// was heard (e.g. "lydia" for "Lygia"); "11 labs" for "ElevenLabs"
        /// is fixed automatically and needs no rule.
        var needsCorrection: Bool {
            guard !heard.isEmpty else { return false }
            let repaired = Vocabulary.correct(heard, vocabulary: [term])
            return squash(repaired) != squash(term)
        }
    }

    /// Letters and digits only, lowercased (spacing-insensitive comparison).
    static func squash(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    struct Analysis {
        let accuracy: Double            // 0...1 word accuracy on the passage
        let results: [TermResult]
        var suggestions: [TermResult] { results.filter { $0.needsCorrection } }
        var missed: [TermResult] { results.filter { $0.heard.isEmpty } }
    }

    static func analyze(transcript: String, terms: [String]) -> Analysis {
        let normalizedTranscript = normalize(transcript)
        let usedTerms = Array(terms.prefix(maxTerms))

        // Passage accuracy: compare against the transcript before "number 1".
        var passagePart = normalizedTranscript
        if let range = normalizedTranscript.range(of: "number 1 ") {
            passagePart = String(normalizedTranscript[..<range.lowerBound])
        }
        let accuracy = wordAccuracy(expected: normalize(passage), actual: passagePart)

        // Term lines: "number N <heard...>" up to the next "number M".
        var heardByIndex: [Int: String] = [:]
        if let regex = try? NSRegularExpression(pattern: "number (\\d+) (.*?)(?= number \\d+ |$)") {
            let ns = normalizedTranscript as NSString
            for match in regex.matches(in: normalizedTranscript, range: NSRange(location: 0, length: ns.length)) {
                guard match.numberOfRanges == 3,
                      let index = Int(ns.substring(with: match.range(at: 1))) else { continue }
                heardByIndex[index] = ns.substring(with: match.range(at: 2))
                    .trimmingCharacters(in: .whitespaces)
            }
        }

        let results = usedTerms.enumerated().map { (i, term) in
            TermResult(term: term, heard: heardByIndex[i + 1] ?? "")
        }
        return Analysis(accuracy: accuracy, results: results)
    }

    /// Lowercase, punctuation stripped, number words as digits, single spaces.
    static func normalize(_ s: String) -> String {
        let cleaned = s.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return NumberWords.digitize(cleaned)
    }

    /// Word-level accuracy = 1 - (edit distance / expected word count).
    static func wordAccuracy(expected: String, actual: String) -> Double {
        let e = expected.split(separator: " ").map(String.init)
        let a = actual.split(separator: " ").map(String.init)
        guard !e.isEmpty else { return 1 }
        let distance = levenshtein(e, a)
        return max(0, 1 - Double(distance) / Double(e.count))
    }

    private static func levenshtein(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
