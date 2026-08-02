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
            return Vocabulary.correct(text, vocabulary: settings.vocabulary)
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

        return Vocabulary.correct(text, vocabulary: settings.vocabulary)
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
    static func correct(_ input: String, vocabulary: [String]) -> String {
        var text = input
        for term in vocabulary {
            let trimmed = term.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = wordParts(of: trimmed)
            guard !parts.isEmpty else { continue }
            let pattern = "\\b" + parts.map { NSRegularExpression.escapedPattern(for: $0) }
                .joined(separator: "[\\s\\-]*") + "\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            text = regex.stringByReplacingMatches(
                in: text, options: [], range: range,
                withTemplate: NSRegularExpression.escapedTemplate(for: trimmed)
            )
        }
        return text
    }

    /// Splits a term into word parts: whitespace/hyphen separated, plus
    /// camel-case boundaries ("MagicTrickGuy" -> Magic, Trick, Guy).
    private static func wordParts(of term: String) -> [String] {
        var parts: [String] = []
        for chunk in term.split(whereSeparator: { $0 == " " || $0 == "-" }) {
            var current = ""
            var previous: Character? = nil
            for ch in chunk {
                if let prev = previous,
                   ch.isUppercase,
                   (prev.isLowercase || prev.isNumber) {
                    if !current.isEmpty { parts.append(current) }
                    current = String(ch)
                } else {
                    current.append(ch)
                }
                previous = ch
            }
            if !current.isEmpty { parts.append(current) }
        }
        return parts
    }
}
