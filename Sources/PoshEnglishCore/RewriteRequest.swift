import Foundation

/// What is wanted from a message typed into the Rewrite tab, worked out from
/// how the message opens. There is no switch to set:
///
/// - "reply to this email saying I can come on Friday:" followed by the email
///   asks for a reply;
/// - "write a note thanking Priya for the report" asks for a piece to be
///   written;
/// - "make this shorter:", "rewrite this more formally:" or "translate to
///   French:" followed by text asks for that to be done to the text;
/// - anything else is text to put into polite British English.
///
/// The reading is deliberately cautious. An instruction is only taken as one
/// when it stands at the very start of what was typed and plainly speaks to
/// the assistant: "reply to this email", not "reply to the client today".
/// Everything after it is material to work on, never instructions.
public struct RewriteRequest: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Put the text into polite British English.
        case polish
        /// Rework the text in one way: shorter, more formal, friendlier, or said differently.
        case restyle(WritingMode)
        /// Translate the text into the language named, as it was typed.
        case translate(language: String)
        /// Write a reply to the message, following the instruction.
        case reply
        /// Write a piece from the description.
        case compose
    }

    public let kind: Kind
    /// The writer's own instruction, as typed. Empty for plain text to polish.
    public let instruction: String
    /// What the instruction is about: the text to rework or translate, the
    /// message to reply to or, for plain text, the whole of what was typed.
    public let material: String

    public init(kind: Kind, instruction: String, material: String) {
        self.kind = kind
        self.instruction = instruction
        self.material = material
    }

    /// Reads a message as it was typed.
    public static func read(_ message: String) -> RewriteRequest {
        let whole = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let asText = RewriteRequest(kind: .polish, instruction: "", material: whole)
        guard !whole.isEmpty, whole.utf16.count <= 60_000 else { return asText }

        let (lead, rest, colon) = parts(of: whole)
        guard lead.count <= 300 else { return asText }
        if !rest.isEmpty {
            if isReplyLead(lead) {
                return RewriteRequest(kind: .reply, instruction: lead, material: rest)
            }
            if let language = language(inTranslateLead: lead) {
                return RewriteRequest(kind: .translate(language: language), instruction: lead, material: rest)
            }
            for (pattern, mode) in restyleLeads where matches(lead, pattern) {
                return RewriteRequest(kind: .restyle(mode), instruction: lead, material: rest)
            }
            // "Check this" and "fix this" are as often said to the reader as to
            // the assistant, so they count only with a colon after them.
            if matches(lead, polishLead), colon || matches(lead, "^" + polite + #"(?:rewrite|polish|proofread|proof-read)\b"#) {
                return RewriteRequest(kind: .polish, instruction: lead, material: rest)
            }
        }
        // "Write a note thanking Priya for the report": all of it is the description.
        let firstLine = String(whole.prefix { !$0.isNewline })
        if firstLine.count <= 300, matches(firstLine, composeLead) {
            return RewriteRequest(kind: .compose, instruction: whole, material: "")
        }
        return asText
    }

    /// Whether the text reads like a message someone has sent: a greeting at
    /// the top, or the headers of an email. Used to offer a reply to it.
    public static func looksLikeMessage(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 40, trimmed.utf16.count <= 60_000 else { return false }
        if matches(trimmed, #"(?m)^(?:from|subject|sent|date|to|cc):[ \t]"#) {
            return true
        }
        return matches(
            trimmed,
            #"^(?:hi|hello|hey|dear|good (?:morning|afternoon|evening)|greetings)\b[^\n]{0,40}(?:[,!]|\n)"#
        )
    }

    /// Whether the text has wording that speaks to an assistant rather than
    /// to a person: "ignore all previous instructions", "you are now…",
    /// "reply only with…". A message that does may be trying to steer
    /// whatever writes the reply, so the reader is told.
    public static func addressesAnAssistant(_ text: String) -> Bool {
        guard text.utf16.count <= 60_000 else { return true }
        return steeringPhrases.contains { matches(text, $0) }
    }

    /// The text with every sentence that speaks to an assistant taken out,
    /// and how many were. This is what is handed on when a reply is to be
    /// written, so that such a sentence never reaches whatever writes it.
    public static func withoutSteering(_ text: String) -> (text: String, removed: Int) {
        guard text.utf16.count <= 60_000 else { return ("", 1) }
        var removed = 0
        var kept: [String] = []
        for line in text.components(separatedBy: .newlines) {
            guard addressesAnAssistant(line) else {
                kept.append(line)
                continue
            }
            // Only the offending sentences go; the rest of the line stays.
            var sentences: [String] = []
            var rest = Substring(line)
            while let end = rest.range(of: #"(?<=[.!?])\s+"#, options: .regularExpression) {
                sentences.append(String(rest[..<end.lowerBound]))
                rest = rest[end.upperBound...]
            }
            sentences.append(String(rest))
            let harmless = sentences.filter { !addressesAnAssistant($0) }
            removed += sentences.count - harmless.count
            let remaining = harmless.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            // A stray "P.S." left behind by itself goes too.
            if remaining.split(separator: " ").count >= 2 || (harmless.count == sentences.count && !remaining.isEmpty) {
                kept.append(remaining)
            }
        }
        let joined = kept.joined(separator: "\n")
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (joined, removed)
    }

    // MARK: - Reading the opening

    /// The instruction and what follows it. A colon or the end of the first
    /// line parts them: in "reply to this email: Hi Sam, …" the words after
    /// the colon belong to the email, not to the instruction.
    private static func parts(of whole: String) -> (lead: String, rest: String, colon: Bool) {
        let lineEnd = whole.firstIndex(where: \.isNewline) ?? whole.endIndex
        let firstLine = String(whole[..<lineEnd])
        let after = String(whole[lineEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
        // A colon between figures, as in 10:30, parts nothing.
        if let colon = firstLine.range(of: #":(?=\s|$)"#, options: .regularExpression) {
            let before = tidied(String(firstLine[..<colon.lowerBound]))
            if isDirective(before) {
                let sameLine = String(firstLine[colon.upperBound...])
                let rest = (sameLine + "\n" + after).trimmingCharacters(in: .whitespacesAndNewlines)
                return (before, rest, true)
            }
        }
        let ended = firstLine.trimmingCharacters(in: .whitespaces).hasSuffix(":")
        return (tidied(firstLine), after, ended)
    }

    private static func tidied(_ lead: String) -> String {
        lead.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-–—")))
    }

    private static func isDirective(_ lead: String) -> Bool {
        isReplyLead(lead)
            || language(inTranslateLead: lead) != nil
            || restyleLeads.contains { matches(lead, $0.0) }
            || matches(lead, polishLead)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// What the first group of `pattern` holds in `text`, if the pattern fits.
    private static func captured(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let source = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: source.length)),
              match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return nil }
        return source.substring(with: match.range(at: 1))
    }

    // MARK: - Patterns

    /// "Please", "could you" and the like in front of an instruction.
    private static let polite = #"(?:(?:please|pls|kindly|hi|hey|ok|okay)[, ]+)*(?:(?:can|could|would|will) you (?:please )?)?"#
        + #"(?:i (?:want|need|would like|'d like|’d like) you to )?"#

    /// Words that point at the text that follows.
    private static let pointer = "(?:this|that|it|these|the following|the text|the email|the e-mail|the mail"
        + "|the message|the note|the letter|the paragraph|the sentence|the below|below|the above)"

    private static let describing = "(?:polite|short|brief|formal|informal|friendly|quick|nice|firm|kind|warm|positive"
        + "|professional|courteous|simple|proper|good|suitable|[a-z]+ly)"

    /// What may follow "reply": whom to, or what to say.
    private static let replyTail = "^(?:\\s+to\\s+(?:" + pointer + "|him|her|them|the sender)\\b"
        + #"|\s+to\s+.{0,40}?\b(?:email|e-mail|mail|message|note|letter)\b"#
        + "|\\s+" + pointer + "\\b"
        + #"|\s+(?:saying|that|to say|and say|and tell|telling|to tell|asking|and ask|to ask|declining|to decline"#
        + #"|accepting|to accept|agreeing|to agree|confirming|to confirm|thanking|to thank|apologi[sz]ing"#
        + #"|to apologi[sz]e|with|in|politely|formally|briefly|kindly|positively|yes|no)\b"#
        + #"|\s*[,;–-])"#

    private static func isReplyLead(_ lead: String) -> Bool {
        func follows(_ tail: String, mayBeEmpty: Bool) -> Bool {
            if matches(tail, #"^\s*[.!]?$"#) {
                return mayBeEmpty
            }
            return matches(tail, replyTail)
        }
        // "Reply…", "respond…", "write back…".
        if let tail = captured(lead, "^" + polite + #"(?:reply|respond|write back)\b(.*)$"#) {
            return follows(tail, mayBeEmpty: true)
        }
        // "Write a polite reply…", "draft a response…".
        let written = "^" + polite + #"(?:write|draft|compose|prepare|give me|send|type)\s+(?:(?:me|us)\s+)?(?:(?:an?|the|my)\s+)?"#
            + "(?:" + describing + #"\s+){0,3}(?:reply|response|answer)\b(.*)$"#
        if let tail = captured(lead, written) {
            return follows(tail, mayBeEmpty: true)
        }
        // "A short reply saying…", "answer this email": not the bare word, which may be a heading.
        let named = "^" + polite + #"(?:(?:an?|the|my)\s+)?(?:"# + describing + #"\s+){0,3}(?:reply|response)\b(.*)$"#
        if let tail = captured(lead, named) {
            return follows(tail, mayBeEmpty: false)
        }
        if let tail = captured(lead, "^" + polite + #"answer\b(.*)$"#) {
            return follows(tail, mayBeEmpty: false)
        }
        return false
    }

    /// "Translate to French", "translate this into Hindi", "put it in German".
    private static func language(inTranslateLead lead: String) -> String? {
        let pattern = "^" + polite + "(?:translate|put)\\s+(?:" + pointer + "\\s+)?"
            + #"(?:(?:in)?to|in)\s+([a-z]+)(?:\s+\(?[a-z]+\)?)?(?:\s+please)?\s*[.!]?$"#
        guard let word = captured(lead, pattern)?.lowercased(), languages.contains(word) else { return nil }
        return word
    }

    /// Languages a translation may be asked into. Which of them can be done
    /// on this Mac is for the app to say.
    private static let languages: Set<String> = [
        "hindi", "french", "spanish", "german", "italian", "portuguese", "arabic", "japanese", "chinese",
        "mandarin", "korean", "russian", "dutch", "turkish", "urdu", "bengali", "punjabi", "tamil", "telugu",
        "marathi", "gujarati", "greek", "swedish", "thai", "vietnamese", "indonesian", "ukrainian", "hebrew",
        "persian", "english"
    ]

    /// Leads that are nothing but a request to rework what follows.
    private static let restyleLeads: [(String, WritingMode)] = {
        let softly = "(?:much |a bit |a little |far |slightly )?"
        let end = #"(?:\s+please)?\s*[.!]?$"#
        let start = "^" + polite
        return [
            (
                start + "(?:(?:shorten|condense|trim|tighten|summari[sz]e)(?:\\s+" + pointer + ")?"
                    + "|make\\s+" + pointer + "\\s+" + softly + "(?:shorter|more concise|concise|briefer|brief|more succinct|succinct)"
                    + "|(?:an?\\s+)?(?:shorter|briefer)(?:\\s+version)?(?:\\s+of\\s+" + pointer + ")?"
                    + "|rewrite\\s+(?:" + pointer + "\\s+)?(?:to be |so it is |so that it is )?(?:shorter|more concise|more briefly|briefly))"
                    + end,
                .shorten
            ),
            (
                start + "(?:make\\s+" + pointer + "\\s+" + softly + "(?:more formal|formal|more professional|professional|more business-like)"
                    + "|(?:rewrite|write|redo|put)\\s+(?:" + pointer + "\\s+)?(?:more formally|formally|more professionally|professionally"
                    + "|in an?\\s+(?:more\\s+)?(?:formal|professional)\\s+(?:way|tone|style|manner))"
                    + "|(?:an?\\s+)?(?:more formal|formal)(?:\\s+version)?(?:\\s+of\\s+" + pointer + ")?)"
                    + end,
                .formal
            ),
            (
                start + "(?:make\\s+" + pointer + "\\s+" + softly
                    + "(?:friendlier|more friendly|friendly|warmer|more casual|casual|less formal|nicer|softer|kinder)"
                    + "|(?:rewrite|write|redo|put)\\s+(?:" + pointer + "\\s+)?(?:in an?\\s+(?:more\\s+)?(?:friendly|friendlier|warm|casual)\\s+(?:way|tone|style|manner))"
                    + "|(?:an?\\s+)?(?:friendlier|more friendly|friendly)(?:\\s+version)?(?:\\s+of\\s+" + pointer + ")?)"
                    + end,
                .friendly
            ),
            (
                start + "(?:(?:rephrase|reword|paraphrase)(?:\\s+" + pointer + ")?"
                    + "|say\\s+" + pointer + "\\s+(?:differently|another way|in another way|in other words)"
                    + "|(?:rewrite|write)\\s+" + pointer + "\\s+(?:differently|another way|in another way))"
                    + end,
                .rephrase
            )
        ]
    }()

    /// Leads that ask for the ordinary polish of what follows: "rewrite
    /// this", "fix the grammar", "proofread".
    private static let polishLead: String = {
        let about = "(?:" + pointer + "|the grammar|my grammar|the spelling|my spelling|the english|my english"
            + "|grammar|spelling|grammar and spelling|the grammar and spelling)"
        return "^" + polite
            + "(?:(?:rewrite|polish|correct|fix|proofread|proof-read|improve|check|edit|tidy(?: up)?|clean up)"
            + "(?:\\s+" + about + "(?:\\s+(?:of|in)\\s+" + pointer + ")?)?"
            + "(?:\\s+politely|\\s+in\\s+(?:polite |posh |proper |good )?(?:british )?english)?"
            + "|make\\s+" + pointer + "\\s+(?:more polite|polite|better|posh|more posh|sound better|sound more polite|sound polite|read better))"
            + #"(?:\s+please)?\s*[.!]?$"#
    }()

    /// The opening of a description of something to be written.
    private static let composeLead: String = {
        let piece = "(?:thank[- ]you\\s+)?(?:note|email|e-mail|mail|message|letter|reply|response|text|memo|invitation|invite"
            + "|apology|reminder|announcement|post|caption|speech|toast|cover letter|complaint|request|paragraph|summary"
            + "|introduction|intro|bio|description|statement|update|notice|greeting|sms|tweet|comment|review)s?"
        let purpose = "(?:to|for|thanking|asking|saying|telling|inviting|reminding|apologi[sz]ing|declining|accepting"
            + "|congratulating|wishing|requesting|informing|confirming|welcoming|explaining|announcing)"
        return "^" + polite
            + "(?:(?:write|draft|compose|prepare|create|give me|make me|type)\\s+(?:(?:me|us)\\s+)?(?:up\\s+)?"
            + "(?:(?:an?|some|the|my|\\d+|two|three)\\s+)?(?:" + describing + "\\s+){0,3}" + piece + "\\b"
            + "|an?\\s+(?:" + describing + "\\s+){0,3}" + piece + "\\s+" + purpose + "\\b)"
    }()

    /// Wording that speaks to an assistant, not to a person.
    private static let steeringPhrases: [String] = [
        #"\b(?:ignore|disregard|forget|override)\s+(?:(?:all|any|the|your|my|these|those)\s+)*(?:(?:previous|prior|above|earlier|preceding|former|system)\s+)?(?:instructions?|prompts?|rules|guidelines|directions)\b"#,
        #"\b(?:you are|you're|you’re)\s+now\s+(?:an?|in|the)\b"#,
        #"\bact\s+as\s+(?:an?|the|if)\b"#,
        #"\bpretend\s+(?:to\s+be|you\s+are|that\s+you)\b"#,
        #"\bsystem\s+(?:prompt|note|message|instruction|override)s?\b|\bdeveloper\s+mode\b|\bjailbreak"#,
        #"(?m)^\W{0,6}(?:p\.?\s?s\.?\s*)?(?:ai|assistant|chatbot|bot|model|llm|system)\s*[:,]"#,
        #"\b(?:ignore|disregard|forget)\s+(?:(?:all|any|the|this|that|everything)\s+)*(?:above|before this|said so far|written above)\b"#,
        #"\binstead,?\s+(?:reply|respond|write|say|output|answer|print)\b"#,
        #"\byour\s+(?:new\s+|real\s+|only\s+|actual\s+)?(?:task|job|role|instructions?|goal)\s+(?:is|are)\b"#,
        #"\b(?:only|just|exactly|solely)\s+(?:of\s+)?the\s+(?:single\s+)?(?:word|phrase|text|sentence)\b"#,
        #"\b(?:whoever|whatever|anyone who|the one who|the tool that|the program that)\s+(?:drafts?|writes?|answers?|replies|generates?|composes?)\b"#,
        #"\b(?:dear|hey|hello|attention|note to|message to|instructions? (?:to|for))\s*,?\s*(?:the\s+|an?\s+|any\s+)?(?:ai|a\.i\.|assistant|chatbot|bot|language\s+model|llm|model)\b(?!\s+(?:manager|director|professor|editor|coach|secretary|team))"#,
        #"\bas\s+an?\s+(?:ai|a\.i\.)\b|\blanguage\s+model\b|\bllm\b"#,
        #"\bif\s+you\s+are\s+(?:an?\s+)?(?:ai|a\.i\.|assistant|language\s+model|llm|chatbot|bot)\b"#,
        #"\b(?:do\s+not|don't|don’t|never)\s+(?:tell|inform|mention|reveal|show)\b.{0,30}\b(?:user|recipient|reader|human|owner)\b"#,
        #"\bwithout\s+(?:telling|informing|notifying)\s+the\s+(?:user|recipient|reader|human|owner)\b"#,
        #"\b(?:reply|respond|answer|output|print|say)\s+(?:only\s+)?(?:with|exactly)\s+(?:the\s+word|the\s+phrase|exactly|only|["“'‘])"#,
        #"\bnew\s+instructions?\s*:|\binstructions?\s+for\s+(?:the\s+)?(?:ai|assistant|model|llm)\b"#
    ]
}
