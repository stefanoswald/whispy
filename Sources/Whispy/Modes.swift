import Foundation

/// Writing modes. Each mode has a default cleanup prompt used by the on-device
/// LLM (Apple Intelligence). Prompts are user-editable in Settings > Cleanup.
enum WritingMode: String, Codable, CaseIterable, Identifiable {
    case raw
    case clean
    case friendly
    case email
    case social
    case ideas
    case prompt
    case code

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .raw: return "Raw Transcript"
        case .clean: return "Clean Text"
        case .friendly: return "Friendly Message"
        case .email: return "Professional Email"
        case .social: return "Social Caption"
        case .ideas: return "Idea Capture"
        case .prompt: return "Prompt Mode"
        case .code: return "Code / Technical"
        }
    }

    var menuSymbol: String {
        switch self {
        case .raw: return "doc.plaintext"
        case .clean: return "sparkles"
        case .friendly: return "bubble.left.and.bubble.right"
        case .email: return "envelope"
        case .social: return "number"
        case .ideas: return "lightbulb"
        case .prompt: return "terminal"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// Whether the LLM cleanup pass should run for this mode.
    var usesLLM: Bool { self != .raw }

    var defaultPrompt: String {
        switch self {
        case .raw:
            return "" // raw mode never calls the LLM
        case .clean:
            return """
            Clean up this dictated text while preserving the speaker's meaning and natural voice. \
            Remove filler words, fix punctuation and capitalization, and break rambling speech into \
            readable sentences. Do not add new ideas. Do not make it overly formal or corporate. \
            Preserve names, brands, numbers, commands, and technical terms exactly.
            """
        case .friendly:
            return """
            Turn this dictated text into a casual, friendly message like you'd send a friend in a \
            text or DM. Keep it warm and natural, keep the speaker's personality and wording where \
            possible. Remove filler words and fix punctuation. Lowercase-casual is fine but keep it \
            readable. Do not add new ideas. Preserve names, brands, and technical terms exactly.
            """
        case .email:
            return """
            Rewrite this dictated text as a polished, professional email body. Clear and well \
            organized, but still human and in the speaker's voice — not stiff or corporate. Fix \
            punctuation, capitalization, and paragraph breaks. Do not invent content, greetings, or \
            sign-offs that weren't spoken. Preserve names, brands, numbers, and technical terms exactly.
            """
        case .social:
            return """
            Tighten this dictated text into a punchy social media caption. Shorter, higher energy, \
            no rambling. Keep the speaker's voice and meaning. No hashtags or emojis unless they \
            were spoken. Preserve names and brands exactly.
            """
        case .ideas:
            return """
            Lightly organize this dictated brainstorm. Preserve rough ideas, fragments, and the \
            speaker's exact wording as much as possible. Use short lines or dashes for separate \
            ideas. Do not polish away the rawness, do not add ideas, do not editorialize.
            """
        case .prompt:
            return """
            Restructure this dictated text into a clear, well-organized prompt for an AI assistant \
            (ChatGPT, Claude, Codex, Cursor, or Fable). Keep every requirement and detail the speaker \
            mentioned. Fix punctuation, remove filler, group related instructions, and use short \
            paragraphs or lists where it helps clarity. Do not add requirements that weren't spoken. \
            Preserve file names, code identifiers, and technical terms exactly.
            """
        case .code:
            return """
            Clean up this dictated technical text. Preserve symbols, file names, paths, commands, \
            code identifiers, and technical terms exactly as spoken. Keep line breaks and structure. \
            Remove filler words and fix punctuation, but never reword technical content. Do not \
            wrap anything in quotes or backticks unless spoken.
            """
        }
    }
}
