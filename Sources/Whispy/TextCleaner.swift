import Foundation

/// Deterministic, rule-based cleanup. Always runs (fast, offline); the
/// on-device LLM pass in `AppleLLMCleaner` runs on top of this for
/// non-raw modes when Apple Intelligence is available.
enum TextCleaner {

    static func clean(_ input: String, mode: WritingMode, settings: WhispySettings) -> String {
        var text = input

        if mode == .raw {
            // Minimal: whitespace + vocabulary only.
            text = normalizeWhitespace(text, preserveNewlines: true)
            return Vocabulary.correct(text, vocabulary: settings.vocabulary, corrections: settings.corrections)
        }

        if settings.removeFillers {
            text = removeFillers(text)
        }
        text = collapseRepeatedWords(text)
        text = fixPunctuationSpacing(text, technical: mode == .code)
        if mode != .code {
            text = splitRamblingSentences(text)
        }
        text = capitalizeSentences(text, fixPersonalI: mode != .code)
        text = normalizeWhitespace(text, preserveNewlines: true)

        // Sensible terminal punctuation for prose-like modes.
        if mode == .clean || mode == .email {
            if let last = text.last, last.isLetter || last.isNumber {
                text += "."
            }
        }

        return Vocabulary.correct(text, vocabulary: settings.vocabulary, corrections: settings.corrections)
    }

    // MARK: - Fillers

    private static func removeFillers(_ input: String) -> String {
        var text = input
        // Standalone hesitation sounds.
        text = text.replacingOccurrences(
            of: "\\b(?:um+|uh+|uhm|erm|hmm+|mmm+|ah{2,})\\b[,.]?\\s*",
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        // Comma-delimited verbal tics: ", you know," ", I mean," ", like,"
        text = text.replacingOccurrences(
            of: ",\\s*(?:you know|i mean|like|sort of|kind of)\\s*,",
            with: ",",
            options: [.regularExpression, .caseInsensitive]
        )
        // Sentence-initial "You know, " / "I mean, "
        text = text.replacingOccurrences(
            of: "(^|[.!?]\\s+)(?:you know|i mean),\\s*",
            with: "$1",
            options: [.regularExpression, .caseInsensitive]
        )
        return text
    }

    private static func collapseRepeatedWords(_ input: String) -> String {
        input.replacingOccurrences(
            of: "\\b(\\w+)(\\s+\\1\\b)+",
            with: "$1",
            options: [.regularExpression, .caseInsensitive]
        )
    }

    // MARK: - Punctuation & spacing

    private static func fixPunctuationSpacing(_ input: String, technical: Bool) -> String {
        var text = input
        // No space before punctuation.
        text = text.replacingOccurrences(of: "[ \\t]+([,.!?;:])", with: "$1", options: .regularExpression)
        if !technical {
            // Space after commas/semicolons/etc. followed by a letter.
            text = text.replacingOccurrences(of: "([,;:!?])([A-Za-z])", with: "$1 $2", options: .regularExpression)
            // Space after a period only when followed by a capital (protects
            // file.swift, example.com, 3.14).
            text = text.replacingOccurrences(of: "(\\.)([A-Z])", with: "$1 $2", options: .regularExpression)
            // Collapse duplicate commas/periods.
            text = text.replacingOccurrences(of: ",{2,}", with: ",", options: .regularExpression)
            text = text.replacingOccurrences(of: "(?<!\\.)\\.\\.(?!\\.)", with: ".", options: .regularExpression)
        }
        return text
    }

    // MARK: - Sentence structure

    /// Splits very long run-on sentences at a coordinating conjunction near
    /// the middle. Conservative: only fires for 28+ word sentences.
    private static func splitRamblingSentences(_ input: String) -> String {
        let sentences = splitKeepingDelimiters(input)
        var out: [String] = []
        for sentence in sentences {
            out.append(splitIfRambling(sentence, depth: 0))
        }
        return out.joined()
    }

    private static func splitIfRambling(_ sentence: String, depth: Int) -> String {
        guard depth < 3 else { return sentence }
        let words = sentence.split(separator: " ")
        guard words.count >= 28 else { return sentence }

        let ns = sentence as NSString
        guard let regex = try? NSRegularExpression(pattern: ",?\\s+(and|but|so|because)\\s+", options: [.caseInsensitive]) else {
            return sentence
        }
        let matches = regex.matches(in: sentence, range: NSRange(location: 0, length: ns.length))
        let middle = ns.length / 2
        // Pick the conjunction closest to the middle, within the middle half.
        let candidates = matches.filter {
            $0.range.location > ns.length / 4 && $0.range.location < (ns.length * 3) / 4
        }
        guard let best = candidates.min(by: { abs($0.range.location - middle) < abs($1.range.location - middle) }) else {
            return sentence
        }
        let first = ns.substring(to: best.range.location).trimmingCharacters(in: .whitespaces)
        var rest = ns.substring(from: best.range.location + best.range.length).trimmingCharacters(in: .whitespaces)
        rest = capitalizeFirstLetter(rest)
        let firstDone = first.hasSuffix(".") || first.hasSuffix("!") || first.hasSuffix("?") ? first : first + "."
        return splitIfRambling(firstDone + " ", depth: depth + 1) + splitIfRambling(rest, depth: depth + 1)
    }

    private static func splitKeepingDelimiters(_ input: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        for ch in input {
            current.append(ch)
            if ".!?\n".contains(ch) {
                pieces.append(current)
                current = ""
            }
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }

    // MARK: - Capitalization

    private static func capitalizeSentences(_ input: String, fixPersonalI: Bool) -> String {
        var text = input
        if fixPersonalI {
            text = text.replacingOccurrences(of: "\\bi\\b", with: "I", options: .regularExpression)
            text = text.replacingOccurrences(of: "\\bi'(m|ll|ve|d)\\b", with: "I'$1", options: .regularExpression)
        }
        var result = ""
        var capitalizeNext = true
        for ch in text {
            if capitalizeNext, ch.isLetter {
                result.append(Character(ch.uppercased()))
                capitalizeNext = false
            } else {
                result.append(ch)
                if ".!?\n".contains(ch) {
                    capitalizeNext = true
                } else if !ch.isWhitespace {
                    // A digit/symbol starts the sentence; stop waiting to capitalize.
                    capitalizeNext = false
                }
            }
        }
        return result
    }

    private static func capitalizeFirstLetter(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst()
    }

    // MARK: - Whitespace

    private static func normalizeWhitespace(_ input: String, preserveNewlines: Bool) -> String {
        var text = input
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        if preserveNewlines {
            text = text.replacingOccurrences(of: " ?\\n ?", with: "\n", options: .regularExpression)
            text = text.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Custom vocabulary

/// Fixes casing/joining of user-defined terms in the transcript, e.g.
/// "magic trick guy" -> "MagicTrickGuy", "open claw" -> "OpenClaw",
/// "fable 5" -> "Fable 5". Matching is case-insensitive and tolerant of
/// spaces/hyphens between the term's word parts.
enum Vocabulary {
    /// Applies learned corrections (heard -> meant) first, then canonical
    /// spelling/casing for every vocabulary term.
    static func correct(_ input: String, vocabulary: [String], corrections: [Correction] = []) -> String {
        var text = input
        for correction in corrections {
            let heard = correction.heard.trimmingCharacters(in: .whitespaces)
            let replacement = correction.replacement.trimmingCharacters(in: .whitespaces)
            guard !heard.isEmpty, !replacement.isEmpty else { continue }
            text = replace(term: heard, with: replacement, in: text)
        }
        for term in vocabulary {
            let trimmed = term.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            text = replace(term: trimmed, with: trimmed, in: text)
        }
        return text
    }

    /// Replaces every spoken variant of `term` with `replacement`. Word parts
    /// may be separated by spaces/hyphens/nothing, and number words match
    /// digits both ways — so the vocabulary entry "ElevenLabs" catches
    /// "11 labs", "eleven labs", and "Eleven-Labs".
    private static func replace(term: String, with replacement: String, in text: String) -> String {
        let parts = wordParts(of: term)
        guard !parts.isEmpty else { return text }
        let pattern = "\\b" + parts.map(alternation(for:)).joined(separator: "[\\s\\-]*") + "\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, options: [], range: range,
            withTemplate: NSRegularExpression.escapedTemplate(for: replacement)
        )
    }

    /// Regex alternation for one word part: the word itself plus its
    /// number-word/digit twin when it has one.
    private static func alternation(for part: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: part)
        let lower = part.lowercased()
        if let digits = NumberWords.wordToDigits[lower] {
            return "(?:\(escaped)|\(digits))"
        }
        if let word = NumberWords.digitsToWord[lower] {
            return "(?:\(escaped)|\(word))"
        }
        return escaped
    }

    /// Splits a term into word parts: whitespace/hyphen separated, plus
    /// camel-case boundaries ("MagicTrickGuy" -> Magic, Trick, Guy) and
    /// letter/digit boundaries ("Fable5" -> Fable, 5).
    static func wordParts(of term: String) -> [String] {
        var parts: [String] = []
        for chunk in term.split(whereSeparator: { $0 == " " || $0 == "-" }) {
            var current = ""
            var previous: Character? = nil
            for ch in chunk {
                var boundary = false
                if let prev = previous {
                    if ch.isUppercase, (prev.isLowercase || prev.isNumber) { boundary = true }
                    if ch.isNumber != prev.isNumber { boundary = true }
                }
                if boundary, !current.isEmpty {
                    parts.append(current)
                    current = ""
                }
                current.append(ch)
                previous = ch
            }
            if !current.isEmpty { parts.append(current) }
        }
        return parts
    }

}

// MARK: - Number words

/// Speech engines write "eleven" as "11" (and occasionally the reverse).
/// Used by vocabulary matching and calibration so both forms are equivalent.
enum NumberWords {
    static let wordToDigits: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4",
        "five": "5", "six": "6", "seven": "7", "eight": "8", "nine": "9",
        "ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13",
        "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
        "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30",
        "forty": "40", "fifty": "50", "sixty": "60", "seventy": "70",
        "eighty": "80", "ninety": "90", "hundred": "100", "thousand": "1000"
    ]

    static let digitsToWord: [String: String] = {
        var map: [String: String] = [:]
        for (word, digits) in wordToDigits where map[digits] == nil { map[digits] = word }
        return map
    }()

    /// Rewrites standalone number words in `text` as digits (lowercase input).
    static func digitize(_ text: String) -> String {
        text.split(separator: " ").map { token in
            wordToDigits[String(token)] ?? String(token)
        }.joined(separator: " ")
    }
}
