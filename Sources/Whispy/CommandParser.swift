import Foundation

/// Result of scanning a raw transcript for spoken commands.
struct ParsedTranscript {
    var text: String
    var copyOnly = false
    var deletePreviousInsertion = false   // utterance was just "scratch that"
    var modeOverride: WritingMode? = nil  // "turn this into an email/prompt"
    var extraInstruction: String? = nil   // "make that shorter/professional/casual"
}

/// Parses spoken voice commands out of a transcript before cleanup runs.
enum CommandParser {

    static func parse(_ raw: String, settings: WhispySettings) -> ParsedTranscript {
        var result = ParsedTranscript(text: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard settings.spokenCommands else { return result }

        // 1. Utterance that is ONLY "scratch that" / "delete that": undo the
        //    previous insertion instead of inserting anything.
        let normalizedAll = normalize(result.text)
        if normalizedAll == "scratch that" || normalizedAll == "delete that" {
            result.deletePreviousInsertion = true
            result.text = ""
            return result
        }

        // 2. Trailing meta commands (may be chained, e.g. "... make that shorter copy only").
        var changed = true
        while changed {
            changed = false
            for (phrase, action) in Self.metaCommands {
                let pattern = "[,.!?\\s]*\\b" + phrase + "\\b[,.!?\\s]*$"
                if let range = result.text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                    result.text.removeSubrange(range)
                    action(&result)
                    changed = true
                }
            }
        }

        // 3. In-text corrections: "scratch that" / "delete that" / "delete last
        //    sentence" removes the preceding sentence (or clause).
        result.text = applyScratch(to: result.text)

        // 4. Structural commands ("new paragraph", "bullet point", ...).
        result.text = applyStructure(to: result.text)

        // 5. Spoken punctuation ("comma", "period", ...), if enabled.
        if settings.spokenPunctuation {
            result.text = applyPunctuation(to: result.text)
        }

        result.text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    // MARK: - Meta commands

    private static let metaCommands: [(String, (inout ParsedTranscript) -> Void)] = [
        ("make that shorter", { $0.extraInstruction = CommandParser.join($0.extraInstruction,"Make it significantly shorter and tighter while keeping the meaning") }),
        ("make that professional", { $0.extraInstruction = CommandParser.join($0.extraInstruction,"Make the tone professional but still human") }),
        ("make that casual", { $0.extraInstruction = CommandParser.join($0.extraInstruction,"Make the tone casual and relaxed") }),
        ("turn this into an email", { $0.modeOverride = .email }),
        ("turn that into an email", { $0.modeOverride = .email }),
        ("turn this into a prompt", { $0.modeOverride = .prompt }),
        ("turn that into a prompt", { $0.modeOverride = .prompt }),
        ("copy only", { $0.copyOnly = true }),
        ("do not insert", { $0.copyOnly = true }),
        ("don['’]t insert", { $0.copyOnly = true })  // straight or curly apostrophe
    ]

    private static func join(_ existing: String?, _ new: String) -> String {
        if let existing, !existing.isEmpty { return existing + ". " + new }
        return new
    }

    // MARK: - Scratch that

    private static func applyScratch(to input: String) -> String {
        var text = input
        let phrases = ["delete last sentence", "scratch that", "delete that"]
        var safety = 0
        while safety < 20 {
            safety += 1
            var earliest: Range<String.Index>? = nil
            for phrase in phrases {
                if let r = text.range(of: "\\b" + phrase + "\\b[,.!?]?", options: [.regularExpression, .caseInsensitive]) {
                    if earliest == nil || r.lowerBound < earliest!.lowerBound { earliest = r }
                }
            }
            guard let range = earliest else { break }

            let before = String(text[..<range.lowerBound])
            let after = String(text[range.upperBound...])
            let trimmedBefore = before.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))

            // Cut back to the previous sentence boundary; if none, drop everything before.
            if let boundary = trimmedBefore.lastIndex(where: { ".!?\n".contains($0) }) {
                let kept = String(trimmedBefore[...boundary])
                text = kept + " " + after
            } else {
                text = after
            }
        }
        return text
    }

    // MARK: - Structure

    private static func applyStructure(to input: String) -> String {
        var text = input
        let rules: [(String, String)] = [
            ("[,.!?]?\\s*\\bnew paragraph\\b[,.!?]?\\s*", "\n\n"),
            ("[,.!?]?\\s*\\bnew line\\b[,.!?]?\\s*", "\n"),
            ("[,.!?]?\\s*\\bbullet point\\b[,.!?]?\\s*", "\n- "),
            ("[,.!?]?\\s*\\bnumbered list\\b[,.!?]?\\s*", "\n1. ")
        ]
        for (pattern, replacement) in rules {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: [.regularExpression, .caseInsensitive])
        }
        return text
    }

    // MARK: - Spoken punctuation

    private static func applyPunctuation(to input: String) -> String {
        var text = input
        // "period" / "full stop" only when at the end of the utterance or
        // followed by a capitalized word — avoids eating "a period of time".
        text = text.replacingOccurrences(
            of: "\\s*\\b(?:[Pp]eriod|[Ff]ull [Ss]top)\\b\\.?(?=\\s+[A-Z]|\\s*$)",
            with: ".",
            options: [.regularExpression]
        )
        let simple: [(String, String)] = [
            ("\\s*\\bcomma\\b", ","),
            ("\\s*\\bquestion mark\\b", "?"),
            ("\\s*\\bexclamation (?:point|mark)\\b", "!"),
            ("\\s*\\bsemicolon\\b", ";"),
            ("\\s*\\bcolon\\b", ":")
        ]
        for (pattern, replacement) in simple {
            text = text.replacingOccurrences(of: pattern, with: replacement,
                                             options: [.regularExpression, .caseInsensitive])
        }
        return text
    }

    // MARK: - Helpers

    private static func normalize(_ s: String) -> String {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
