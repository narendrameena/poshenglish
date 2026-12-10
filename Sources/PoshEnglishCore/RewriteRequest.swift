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
///
/// When it is known which part of a message was pasted and which was typed
/// (see `read(_:pasted:names:)`), the two are told apart by that instead.
/// What was pasted is material wherever it stands and is never read for
/// instructions; what was typed beside it is the writer's own note, and is
/// read freely for what it asks.
///
/// What was typed is read as it was meant and not as it came out: "writ a
/// emial", "trasnlate to hidni" and "mkae it shortr" are instructions all
/// the same (see `steadied(_:)`). Only the reading is forgiving. The words
/// themselves are handed on exactly as they were typed.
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
        /// Answer a question, or do what is asked, as in a conversation:
        /// "what does 'per se' mean?", "summarise this", "give me three
        /// ways to say thank you".
        case ask
    }

    /// Whom a line typed by itself is for.
    public enum Addressee: Equatable, Sendable {
        /// The assistant: a question about words or facts, or a request
        /// to explain, list or write something.
        case assistant
        /// Someone else: a message of the writer's own, to be polished.
        case reader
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
        // Read as it was meant: "trasnlate to hidni" is "translate to Hindi".
        let said = steadied(lead)
        if !rest.isEmpty {
            if isReplyLead(said) {
                return RewriteRequest(kind: .reply, instruction: lead, material: rest)
            }
            if let language = language(inTranslateLead: said) {
                return RewriteRequest(kind: .translate(language: language), instruction: lead, material: rest)
            }
            if matches(said, summaryLead) {
                return RewriteRequest(kind: .ask, instruction: lead, material: rest)
            }
            for (pattern, mode) in restyleLeads where matches(said, pattern) {
                return RewriteRequest(kind: .restyle(mode), instruction: lead, material: rest)
            }
            // "Check this" and "fix this" are as often said to the reader as to
            // the assistant, so they count only with a colon after them.
            // "Rewrite this", "make this polite" and "fix my grammar" are
            // said to no one else.
            if matches(said, polishLead), colon || matches(said, plainlyPolish) {
                return RewriteRequest(kind: .polish, instruction: lead, material: rest)
            }
            // "Turn this into bullet points:", "is this correct:": something
            // else asked of the text that follows the colon.
            if colon, matches(said, asksOfWhatFollows) {
                return RewriteRequest(kind: .ask, instruction: lead, material: rest)
            }
        }
        // "Write a note thanking Priya for the report": all of it is the description.
        let firstLine = String(whole.prefix { !$0.isNewline })
        if firstLine.count <= 300, matches(steadied(firstLine), composeLead) {
            return RewriteRequest(kind: .compose, instruction: whole, material: "")
        }
        // "What is the past tense of lie?": plainly for the assistant.
        if addressee(of: whole) == .assistant {
            return RewriteRequest(kind: .ask, instruction: whole, material: "")
        }
        return asText
    }

    // MARK: - What was typed, and what was pasted

    /// The most that is taken as a note about what was pasted. Typing
    /// longer than this is the writer's own text, with something pasted
    /// into it.
    public static let longestNote = 1_500

    /// Reads a message in which what was pasted is known apart from what
    /// the writer typed.
    ///
    /// What was pasted is material and nothing else: it is never read for
    /// instructions, wherever it stands, so nothing in an email can pass
    /// for the writer's own wish. What was typed beside it is the writer's
    /// note. It may come before the pasted text or after it, run over
    /// several lines, and give background as well as say what is wanted:
    /// "this is from my landlord, he wants to raise the rent. reply that I
    /// do not agree". A note that asks for a reply gets one, with the whole
    /// note as guidance. So does a note that says what to say ("tell her
    /// Thursday suits me"), or any note at all beside a message that greets
    /// the writer by name, since that is a message they were sent. A note
    /// that asks for the text to be shortened, translated or corrected gets
    /// that done to what was pasted. Any other note is an instruction all
    /// the same, and what it asks is done with what was pasted. Only a
    /// note too long to be one leaves everything as text to polish.
    ///
    /// A message that was pasted whole, with nothing typed beside it, is
    /// text to polish and nothing else, however it opens. When nothing of
    /// any length was pasted, the message is the writer's own typing and is
    /// read by its opening, as `read(_:)` does.
    /// - Parameters:
    ///   - pasted: The pieces of text that were pasted into the message.
    ///   - names: Names the writer goes by. Used only to tell a message
    ///     sent to them from one they are about to send.
    public static func read(_ message: String, pasted: [String], names: [String] = []) -> RewriteRequest {
        let whole = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard whole.utf16.count <= 60_000, let parts = sorting(whole, pasted: pasted) else {
            return read(whole)
        }
        let own = parts.typed
        let asText = RewriteRequest(kind: .polish, instruction: "", material: whole)
        guard !own.isEmpty, own.count <= longestNote else { return asText }
        // The note is read as it was meant, and handed on as it was typed.
        let said = steadied(own)
        let lead = tidied(said)
        if let language = language(inTranslateLead: lead) {
            return RewriteRequest(kind: .translate(language: language), instruction: own, material: parts.material)
        }
        if matches(lead, summaryLead) {
            return RewriteRequest(kind: .ask, instruction: own, material: parts.material)
        }
        for (pattern, mode) in restyleLeads where matches(lead, pattern) {
            return RewriteRequest(kind: .restyle(mode), instruction: own, material: parts.material)
        }
        // "Polish my reply below": a draft of the writer's own, to be put right.
        if matches(lead, polishLead) || ownDraftNotes.contains(where: { matches(said, $0) }) {
            return RewriteRequest(kind: .polish, instruction: own, material: parts.material)
        }
        if asksForReply(said) {
            return RewriteRequest(kind: .reply, instruction: own, material: parts.material)
        }
        // "What does he want?", "summarise this", "is this polite enough?":
        // a question about what was pasted, or something to do with it.
        // "Turn this into bullet points" and "make it sound more confident"
        // are something to be done to it, and not a reply to it either.
        if asksAbout.contains(where: { matches(said, $0) }) || matches(lead, reworksIt) {
            return RewriteRequest(kind: .ask, instruction: own, material: parts.material)
        }
        if looksLikeMessage(parts.material), matches(said, saysWhatToSay) || isAddressed(parts.material, to: names) {
            return RewriteRequest(kind: .reply, instruction: own, material: parts.material)
        }
        // Anything else typed beside pasted text is still the writer's
        // word on what to do with it, and is done as asked.
        return RewriteRequest(kind: .ask, instruction: own, material: parts.material)
    }

    /// Whom words typed by themselves are for, going by their wording.
    ///
    /// A question about language ("what is the past tense of lie?", "how
    /// do I say no politely?") or a request to explain, define, list or
    /// write is for the assistant. A statement, an instruction to a person
    /// or anything with a greeting or a sign-off is a message for someone
    /// else, to be polished. A short question that is neither goes by what
    /// it is about: the day's affairs (a meeting, an order, tomorrow) and
    /// anything said to "you" are for someone else, since the assistant
    /// knows nothing of them; a question about the world at large is for
    /// the assistant. The wording cannot always tell, so whichever way a
    /// short question is taken, the other way is offered under the answer.
    public static func addressee(of typed: String) -> Addressee {
        let asTyped = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asTyped.isEmpty, asTyped.count <= 400, !asTyped.contains("\n\n") else { return .reader }
        let own = steadied(asTyped)
        if readerMarks.contains(where: { matches(own, $0) }) {
            return .reader
        }
        if assistantLeads.contains(where: { matches(own, $0) }) {
            return .assistant
        }
        // "I need a few ideas for a leaving card" is asked of the assistant.
        // "I need a few ideas from you all" is asked of colleagues.
        if matches(own, wantsSomeWritten), !matches(own, #"\b(?:you|your|u|ur|we|our|us|everyone|anyone|all)\b"#) {
            return .assistant
        }
        // "Explain the present perfect" is for the assistant. "Explain the
        // delay to the client" and "translate the document by Monday" are
        // for a colleague: they are about the day's affairs, or say whom to.
        if matches(own, doable) {
            // "Explain why you were late" and "list the items we need" are
            // said to the people they are about.
            let toSomeone = matches(own, affairs) || matches(own, #"\bto (?:the|him|her|them|my|our|your)\b"#)
                || matches(own, doable + #".*\b(?:you|your|u|ur|we|our|us)\b"#)
            return toSomeone ? .reader : .assistant
        }
        // "Show me how to write a CV" is asked of the assistant. "Show me
        // what you have so far" is asked of a colleague.
        if matches(own, asksToBeShown) {
            return matches(own, #"\b(?:you|your|u|ur)\b"#) ? .reader : .assistant
        }
        // "Give me the keys", "help me move the boxes": said to whoever
        // can. What is asked of the assistant in these words ("give me
        // three ways to say no") has been known for that already.
        if matches(own, "^" + opening + #"(?:give|show|help|bring|get|send|pass|lend|hand|find|buy|book|call|text|email) me\b"#) {
            return .reader
        }
        guard isShortQuestion(own) else { return .reader }
        if matches(own, affairs) {
            return .reader
        }
        if matches(own, askedOfAssistant) {
            return .assistant
        }
        return matches(own, toSomeone) ? .reader : .assistant
    }

    /// Whether words typed by themselves are a short question or request:
    /// the kind that may be for the assistant or for someone else.
    public static func isShortQuestion(_ typed: String) -> Bool {
        let own = steadied(typed.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !own.isEmpty, own.count <= 200, !own.contains("\n\n") else { return false }
        return own.hasSuffix("?") || matches(own, questionLead)
    }

    /// Whether words typed by themselves open the way something asked of
    /// the assistant does: "write…", "fix…", "I need…". Most such lines
    /// are plainly for it or plainly not; where one has been taken as a
    /// message to polish, doing what it says is offered beneath.
    public static func isShortRequest(_ typed: String) -> Bool {
        let own = steadied(typed.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !own.isEmpty, own.count <= 200, !own.contains("\n\n") else { return false }
        return matches(own, requestLead)
    }

    /// Whether words typed by themselves ask for a reply to something that
    /// they point at but do not hold: "reply to this", "write a polite
    /// reply to it". With nothing handed over there is nothing to reply
    /// to, and the writer is told so.
    public static func wantsReplyToSomething(_ typed: String) -> Bool {
        let own = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !own.isEmpty, own.count <= 200, !own.contains(where: \.isNewline) else { return false }
        return matches(tidied(steadied(own)), replyToWhat)
    }

    /// Whether words typed by themselves say what to do with a text and
    /// hold no text: "translate this to Hindi", "make it shorter", "reply
    /// to this", "is this correct". Sent with nothing before them to point
    /// at, they wait for the text to follow.
    public static func waitsForText(_ typed: String) -> Bool {
        let own = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !own.isEmpty, own.count <= 160, !own.contains(where: \.isNewline) else { return false }
        let said = tidied(steadied(own))
        if matches(said, replyToWhat) {
            return true
        }
        // "Check this" and "fix this" are as often said to someone else.
        if matches(said, polishLead) {
            return matches(said, plainlyPolish)
        }
        if language(inTranslateLead: said) != nil || matches(said, summaryLead) || restyleLeads.contains(where: { matches(said, $0.0) }) {
            return true
        }
        // "Turn this into bullet points", "is this correct": plainly
        // about a piece of writing. "Turn this off" and "explain this to
        // the client" are not.
        return matches(said, asksOfWhatFollows) && matches(said, aboutWriting)
            && !matches(said, #"\bto (?:the|him|her|them|my|our)\b"#) && !matches(said, affairs)
    }

    /// Whether words typed by themselves ask for a text to be put right and
    /// name no text: "correct this sentence", "fix my grammar", "proofread".
    /// Unlike "make it shorter", they are never about the answer above,
    /// which has been put right already: they wait for the text to follow,
    /// whatever has gone before.
    public static func asksForTextToPolish(_ typed: String) -> Bool {
        let own = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !own.isEmpty, own.count <= 160, !own.contains(where: \.isNewline) else { return false }
        let said = tidied(steadied(own))
        return matches(said, polishLead) && matches(said, plainlyPolish)
            && !matches(said, #"\bit\b"#) && !matches(said, "^" + polite + #"make\b"#)
    }

    /// Whether a question typed by itself points at something handed over
    /// earlier: "what does this mean?", "summarise it", "is the email
    /// polite?". It is then answered with that text in front of it.
    public static func pointsAtEarlier(_ typed: String) -> Bool {
        let own = steadied(typed.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !own.isEmpty, own.count <= 300 else { return false }
        return matches(
            own,
            #"\b(?:this|it|above|he|she|they|the (?:email|e-mail|mail|message|text|letter|note|paragraph|article|document|sender))\b"#
        )
    }

    /// `typed` as it was meant, for reading: the words that instructions
    /// are recognised by, put right where they were mistyped. "Wrtie a
    /// replay" reads as "write a reply". Nothing else is touched, and what
    /// is handed on to be polished or answered is always the text as it
    /// was typed.
    public static func steadied(_ typed: String) -> String {
        HurriedTyping.steadied(typed)
    }

    /// Whether words typed by themselves are a courtesy and nothing more:
    /// "thanks", "great", "ok". In the middle of a conversation they are
    /// said to the assistant; at the start of one they are text to polish.
    public static func isCourtesy(_ typed: String) -> Bool {
        matches(
            steadied(typed.trimmingCharacters(in: .whitespacesAndNewlines)),
            "^" + opening + #"(?:thanks|thank you|thx|cheers|great|perfect|nice|good|cool|ok|okay|lovely|brilliant)"#
                + #"(?:\s+(?:a lot|so much|very much|that helps|that is all|got it))?[\s!.]*$"#
        )
    }

    /// What words typed by themselves ask to have done to the answer above
    /// them, when that is all they are: "make it shorter", "more formal",
    /// "translate to French". Nil for anything else.
    public static func bareRequest(_ typed: String) -> Kind? {
        let lead = tidied(steadied(typed.trimmingCharacters(in: .whitespacesAndNewlines)))
        guard !lead.isEmpty, lead.count <= 80, !lead.contains(where: \.isNewline) else { return nil }
        if let language = language(inTranslateLead: lead) {
            return .translate(language: language)
        }
        for (pattern, mode) in restyleLeads where matches(lead, pattern) {
            return .restyle(mode)
        }
        return nil
    }

    /// The writer's own words and what was pasted, when a message has both.
    /// Nil when nothing of any length was pasted, when what was pasted has
    /// been changed since and is no longer to be found, or when nothing was
    /// typed beside it.
    public static func parting(_ message: String, pasted: [String]) -> (typed: String, material: String)? {
        guard let parts = sorting(message, pasted: pasted), !parts.typed.isEmpty else { return nil }
        return parts
    }

    /// Whether any of what was pasted, of any length, is still in the message.
    public static func holdsPasted(_ message: String, pasted: [String]) -> Bool {
        sorting(message, pasted: pasted) != nil
    }

    /// What was typed (which may be nothing) and what was pasted. Nil when
    /// nothing of any length that was pasted is to be found in the message.
    private static func sorting(_ message: String, pasted: [String]) -> (typed: String, material: String)? {
        var found: [Range<String.Index>] = []
        for piece in pasted {
            let wanted = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            // A word or a name pasted into a sentence of one's own is one's own.
            guard wanted.count >= 40 || wanted.contains(where: \.isNewline) else { continue }
            var search = message.startIndex..<message.endIndex
            while let range = message.range(of: wanted, range: search) {
                if !found.contains(where: { $0.overlaps(range) }) {
                    found.append(range)
                    break
                }
                search = range.upperBound..<message.endIndex
            }
        }
        guard !found.isEmpty else { return nil }
        found.sort { $0.lowerBound < $1.lowerBound }
        var typed: [String] = []
        var material: [String] = []
        var start = message.startIndex
        for range in found {
            typed.append(String(message[start..<range.lowerBound]))
            material.append(String(message[range]))
            start = range.upperBound
        }
        typed.append(String(message[start...]))
        let own = typed
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        return (typed: own, material: material.joined(separator: "\n\n"))
    }

    /// Whether words typed by themselves ask for a reply to something given
    /// earlier in the conversation: "reply saying yes", "write a polite
    /// reply to it".
    public static func asksForReplyToEarlier(_ typed: String) -> Bool {
        let asTyped = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asTyped.isEmpty, asTyped.count <= 600, !looksLikeMessage(asTyped) else { return false }
        let own = steadied(asTyped)
        return asksForReply(own) && !ownDraftNotes.contains { matches(own, $0) }
    }

    /// Whether words typed after a reply has been written ask for it to be
    /// changed: "make it firmer", "add that I am away next week", "do not
    /// mention the delay".
    public static func asksToChangeReply(_ typed: String) -> Bool {
        let own = steadied(typed.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !own.isEmpty, own.count <= 300, !own.contains("\n\n") else { return false }
        return matches(own, changeLead)
    }

    /// Whether a message opens by greeting one of `names`: "Hi Sam," when
    /// the writer is Sam. A message that greets the writer was sent to them.
    public static func isAddressed(_ message: String, to names: [String]) -> Bool {
        let opening = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard let greeted = captured(
            opening,
            #"^(?:hi|hello|hey|dear|good (?:morning|afternoon|evening)|greetings)[ ,]+"#
                + #"(?:(?:mr|mrs|ms|miss|dr|prof|professor)\.?\s+)?([A-Za-z][A-Za-z'’-]+)"#
        )?.lowercased(), greeted.count >= 3 else { return false }
        return names.contains { name in
            let own = name.lowercased()
            return own.count >= 3 && (own == greeted || own.hasPrefix(greeted) || greeted.hasPrefix(own))
        }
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
            if isDirective(steadied(before)) {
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
            || matches(lead, summaryLead)
            || matches(lead, asksOfWhatFollows)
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
    private static let polite = #"(?:(?:please|pls|plz|kindly|hi|hey|hello|ok|okay|so|now)[, ]+)*"#
        + #"(?:(?:can|could|would|will) you (?:please |kindly )?)?"#
        + #"(?:i (?:want|need|would like|'d like|’d like) you to )?"#
        + #"(?:(?:please )?help me (?:to |with )?)?"#

    /// Words that point at the text that follows.
    private static let pointer = "(?:(?:this|that|the|these|the following)\\s+(?:text|email|e-mail|mail|message|note|letter"
        + "|paragraph|sentences?|draft|piece|wording)|this|that|it|these|the following|the below|below|the above)"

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

    /// "Please", "hey" and the like in front of something said to the assistant.
    private static let opening = #"(?:(?:please|pls|plz|hey|hi|hello|ok|okay|so|and|also|now|siri|hey siri)[, ]+)*"#

    /// Words that show a question to be about language.
    private static let aboutLanguage = "(?:mean|means|meaning|meant|say|said|spell|spelt|spelled|spelling|pronounce|pronunciation"
        + "|phrase|phrased|word|words|wording|sentence|grammar|grammatical|tense|plural|singular|verb|noun|adjective|adverb"
        + "|preposition|article|comma|apostrophe|punctuation|idiom|synonym|synonyms|antonym|opposite|english|british|american"
        + "|polite|politely|formal|formally|informal|rude|correct|incorrect|difference|translate|translation|example|examples"
        + "|abbreviation|acronym|stand for|stands for|capital letter|capitalise|capitalize|hyphen|pronoun|conjunction|clause"
        + "|passive|subjunctive|conditional|present perfect|past perfect|present simple|past simple|vocabulary|proverb|slang)"

    /// Languages by name, for "translate good morning to Hindi".
    private static let languageNames = "(?:hindi|french|spanish|german|italian|portuguese|arabic|japanese|chinese|mandarin|korean"
        + "|russian|dutch|turkish|urdu|bengali|punjabi|tamil|telugu|marathi|gujarati|greek|swedish|thai|english|latin)"

    /// Openings that are plainly for the assistant.
    private static let assistantLeads: [String] = [
        // A hello to the assistant itself, a thank-you, and what is asked of any assistant.
        "^" + opening + #"(?:hi|hello|hey|good (?:morning|afternoon|evening))(?:\s+(?:there|siri|posh\w*))?[\s!.]*$"#,
        "^" + opening + #"(?:who|what) are you\b"#,
        "^" + opening + #"what can you do\b"#,
        "^" + opening + #"how are you\b[\s?!.]*$"#,
        // Questions about words and writing.
        "^" + opening + #"(?:what|whats|what's|what’s|which|who|whom|whose|why|how|when|where|is|are|does|do|did|can|could|should|would)\b.*\b"#
            + aboutLanguage + #"\b"#,
        "^" + opening + #"(?:meaning|definition|synonyms?|antonyms?|opposite|plural|past tense|past participle|spelling|pronunciation) (?:of|for)\b"#,
        "^" + opening + #"(?:define|explain|describe|compare|summari[sz]e)\b.*\b"# + aboutLanguage + #"\b"#,
        "^" + opening + #"translate\b.*\b(?:to|into|in)\s+"# + languageNames + #"\b"#,
        "^" + opening + #"(?:tell|give|show|teach|help|find|get)\s+me\b.*\b"# + aboutLanguage + #"\b"#,
        "^" + opening + #"(?:write|draft|compose)\s+(?:me\s+)?(?:a|an|some|\d+|two|three|four|five)\b"#,
        // "Prepare a polite refusal", "make a list of things to pack": something written, to be made.
        "^" + opening + #"(?:(?:can|could|would|will) you (?:please )?)?"#
            + #"(?:write|draft|compose|prepare|create|make|generate|produce|come up with|think of|give me|suggest)\s+(?:me\s+|us\s+)?"#
            + #"(?:a|an|some|\d+|two|three|four|five|ten|a few|another)\s+(?:[a-z-]+\s+){0,3}"# + written + #"\b"#,
        "^" + opening + #"(?:can|could|would|will) you (?:please )?"#
            + #"(?:explain|define|teach|tell me (?:a|the|about|how|why|what|more)|suggest|list|recommend|summari[sz]e)\b"#,
        "^" + opening + #"(?:what|whats|what's|what’s) (?:is|are|was|were)?\s*(?:a|an|the)?\s*"#
            + #"(?:capital|population|difference|meaning|definition|formula|square root|sum|plural|past)\b"#,
        "^" + opening + #"(?:how (?:do|can|should|would|to)|what is the (?:best|right|proper|correct|polite) way to) (?:i |you |we |one )?"#
            + #"(?:say|write|phrase|spell|pronounce|address|sign off|start|end|open|close|reply|respond|decline|refuse|apologi[sz]e"#
            + #"|ask|thank|greet|use)\b"#,
        // "What should I write in a leave email?", "how can I tell him no?"
        "^" + opening + #"(?:what|how) (?:should|shall|can|could|do|would) (?:i|we|one) "#
            + #"(?:say|write|put|reply|respond|answer|tell|ask|word|phrase|start|begin|end|open|close)\b"#,
        // "Another word for happy", "a better way to say no".
        "^" + opening + #"(?:another|a better|a different|a nicer|a politer|a shorter|a simpler|a more [a-z]+|other|better) "#
            + #"(?:word|words|way|ways|phrase|term|name|expression) (?:for|to|of)\b"#,
        // "Write this in British English", "say it more politely".
        "^" + opening + #"(?:(?:can|could|would|will) you (?:please )?)?(?:write|say|put)\s+(?:this|that|it|these|the following)\s+"#
            + #"(?:in|as|more|less|like|using|without|differently|politely|formally|nicely|simply|clearly|better)\b"#,
        // "I want to know the difference between its and it's".
        "^" + opening + #"i (?:want|need|would like|'d like|’d like|wish) to (?:know|understand|learn|ask)\b.*\b"#
            + aboutLanguage + #"\b"#,
        // "I need help with my English".
        "^" + opening + #"i (?:need|want|would like) (?:some |a bit of |a little )?help (?:with|in|on) (?:my |the |this |an? )?"#
            + #"(?:english|grammar|spelling|writing|wording|pronunciation|vocabulary|punctuation|email|e-mail|letter|essay|cv"#
            + #"|resume|cover letter|sentence|paragraph)\b"#,
        // "'Affect' or 'effect'": two wordings set side by side.
        #"["“‘'][^"”’']{2,80}["”’'] or ["“‘'][^"”’']{2,80}["”’']"#
    ]

    /// Things that are written, and so can be asked of the assistant.
    private static let written = "(?:email|e-mail|mail|message|note|letter|reply|response|answer|refusal|apology|invitation|invite"
        + "|reminder|announcement|summary|list|plan|outline|paragraph|sentence|sentences|subject line|subject lines|caption|title"
        + "|titles|headline|bio|speech|toast|poem|story|joke|essay|post|tweet|text|cover letter|introduction|intro|agenda"
        + "|description|slogan|name|names|question|questions|example|examples|idea|ideas|option|options|way|ways|version|versions"
        + "|alternative|alternatives|synonym|synonyms|phrase|phrases|word|words|tip|tips|template|checklist|script|statement)"

    /// Things the assistant can do with words, asked for outright:
    /// "explain…", "rewrite…", "suggest…".
    /// Not "list will be ready by noon", where the word is no instruction.
    private static let doable = "^" + opening + #"(?:(?:can|could|would|will) you (?:please )?)?"#
        + #"(?:suggest|recommend|list|brainstorm|outline|explain|define|describe|compare|translate|summari[sz]e|rewrite|rephrase"#
        + #"|reword|paraphrase|proofread|simplify|calculate|convert"#
        + #"|name(?=\s+(?:me\s+)?(?:a|an|the|some|\d+|two|three|four|five|ten|a few)\b))\b"#
        + #"(?!\s+(?:will|is|was|has|had|would|should|can|could|are|were|of)\b)"#

    /// Marks of a message for someone else: a greeting with a name, a sign-off.
    private static let readerMarks: [String] = [
        #"^(?:hi|hello|hey|dear|good (?:morning|afternoon|evening))\s+[a-z]+\s*[,!]"#,
        #"\b(?:regards|sincerely|best wishes|yours)\b|\bcheers,"#,
        #"\n[ \t]*(?:thanks|thank you|many thanks|cheers|best)[.,!]?\s*$"#
    ]

    /// "I need a few ideas", "I want three subject lines": something
    /// written, wanted from the assistant.
    private static let wantsSomeWritten = "^" + opening
        + #"i (?:need|want|would like|'d like|’d like)\s+(?:a|an|some|\d+|two|three|four|five|ten|a few|another)\s+(?:[a-z-]+\s+){0,3}"#
        + #"(?:synonyms?|words?|phrases?|examples?|ideas?|ways|tips|alternatives?|options|versions?|names?|titles?|captions?"#
        + #"|slogans?|subject lines?|headlines?|sentences?|questions?)\b"#

    /// "Show me how to…", "tell me why…", "help me write…": asked of the
    /// assistant, unless it is about "you".
    private static let asksToBeShown = "^" + opening
        + #"(?:(?:show|tell|teach) me (?:how|why|what|when|where|which|who)\b"#
        + #"|help me (?:to )?(?:write|draft|compose|reply|respond|answer|say|phrase|word|reword|rewrite|rephrase|translate"#
        + #"|explain|understand|learn|polish|correct|fix|improve|shorten|summari[sz]e|spell|pronounce|practi[sc]e)\b)"#

    /// The opening of something that may be asked of the assistant, said
    /// outright: "write…", "fix…", "I need…".
    private static let requestLead = "^" + opening + #"(?:(?:can|could|would|will) you (?:please )?)?"#
        + #"(?:write|draft|compose|prepare|list|suggest|recommend|find|check|fix|correct|improve|rewrite|rephrase|reword"#
        + #"|shorten|simplify|proofread|polish|help|turn|convert|i need|i want|i would like|i'd like|i’d like)\b"#

    /// A reply asked for to something pointed at: "reply to this", "write
    /// a polite reply to it", or the bare word "reply".
    private static let replyToWhat = "^" + polite
        + #"(?:(?:reply|respond|write back)|answer(?=\s)"#
        + #"|(?:write|draft|compose|prepare|give me|type)\s+(?:(?:me|us)\s+)?(?:(?:an?|the|my)\s+)?(?:"# + describing
        + #"\s+){0,3}(?:reply|response|answer))"#
        + #"(?:\s*[.!]?$|\s+(?:to\s+)?(?:this|that|it|these|the following|the below|below|the above)\b)"#

    /// The opening of a question or request that says nothing of whom it is for.
    private static let questionLead = "^" + opening
        + #"(?:what|whats|what's|what’s|which|who|whom|whose|why|how|when|where|tell me|give me|show me|help me|make|create|generate"#
        + #"|define|explain|describe|compare|summari[sz]e|translate|can you|could you|would you|will you|do you|are you|is it|is this"#
        + #"|is there)\b"#

    /// The day's affairs: what only the people concerned can know about.
    private static let affairs = #"\b(?:meeting|call|appointment|tomorrow|today|tonight|yesterday|weekend|monday|tuesday|wednesday"#
        + #"|thursday|friday|saturday|sunday|next week|this week|last week|deadline|order|delivery|invoice|payment|refund|booking"#
        + #"|booked|room|office|report|file|attachment|email|e-mail|document|draft|slides|presentation|project|flight|train|ticket"#
        + #"|parcel|package|shipment|lunch|dinner|arrive|arrived|o'clock|o’clock)\b|\b\d{1,2}(?::\d{2})?\s*(?:am|pm)\b"#

    /// "Can you write a poem", "could you tell me a joke": asked of the assistant.
    private static let askedOfAssistant = "^" + opening + #"(?:can|could|would|will) you (?:please )?"#
        + #"(?:write|make|create|generate|give me|tell me|show me|translate|describe|compare|proofread|rewrite|rephrase|polish|correct"#
        + #"|help me (?:write|say|phrase|understand|reply|draft|spell|with (?:my |the )?(?:english|grammar|spelling|writing)))\b"#

    /// Said to someone: "you", "we", "our".
    private static let toSomeone = #"\b(?:you|your|yours|u|ur|we|our|us|my|mine)\b"#

    /// A note beside pasted text that puts a question about it, or asks
    /// for something to be done with it other than a rewrite.
    private static let asksAbout: [String] = [
        #"\?\s*$"#,
        "^" + opening + #"(?:what|whats|what's|what’s|why|how|who|whom|which|when|where|is|are|does|do|did|can|could|should|would|will)\b"#,
        "^" + opening + #"(?:explain|summari[sz]e|sum up|tl;?dr|tell me|give me|list|show me|find|extract|pull out|check (?:if|whether)"#
            + #"|describe|analy[sz]e|review|rate|compare|count|help me understand|key points|main points)\b"#
    ]

    /// A note beside pasted text that asks for it to be reworked in a way
    /// that has no name here: "turn this into bullet points", "rewrite as
    /// a formal letter", "make it sound more confident".
    private static let reworksIt = "^" + opening + #"(?:(?:can|could|would|will) you (?:please )?)?"#
        + #"(?:(?:turn|convert|format|reformat|rewrite|reword|rephrase|paraphrase|proofread|simplify|expand|elaborate"#
        + #"|shorten|lengthen|condense|polish|improve|fix|correct|edit|tidy|clean up|restructure|reorgani[sz]e|bullet"#
        + #"|highlight|extract|translate|continue)\b"#
        + #"|(?:make|put|write|change|keep)\s+(?:"# + pointer + #")\b)"#

    /// Something asked of the text that follows, which only a colon marks
    /// off: "turn this into bullet points:", "fix the grammar in this but
    /// keep it casual:", "is this correct:". Nothing said to "you" or
    /// "we": that is a message for someone else that happens to have a
    /// colon in it.
    private static let asksOfWhatFollows = "^" + polite + #"(?![^\n]*\b(?:you|your|we|our)\b)"#
        + #"(?:(?:turn|convert|change|make|put|explain|simplify|expand|improve|format|reformat|rewrite|reword|rephrase"#
        + #"|paraphrase|proofread|correct|fix|polish|edit|analy[sz]e|summari[sz]e|translate|shorten|extend|elaborate on"#
        + #")\b[^\n]{0,80}?\b(?:"# + pointer + #")\b[^\n]{0,80}$"#
        + #"|(?:write|say)\s+(?:"# + pointer + #")\s+(?:in|as|more|less|like|using|with|without|differently|politely"#
        + #"|formally|nicely|simply|clearly|better)\b[^\n]{0,80}$"#
        + #"|(?:what|why|how|is|are|does|do|can|could|should|would)\b[^\n]{0,60}?\b(?:"# + pointer + #")\b[^\n]{0,40}?"#
        + #"\b(?:mean|means|correct|right|grammatical|grammatically|polite|rude|formal|proper english|good english"#
        + #"|sound|sounds|read|reads|make sense|makes sense)\b[^\n]{0,30}$)"#

    /// Polish leads that are said to no one but the assistant, and so need
    /// no colon after them: "rewrite this", "make this polite", "fix my
    /// grammar", "correct this sentence".
    private static let plainlyPolish = "^" + polite
        + #"(?:(?:rewrite|polish|proofread|proof-read)\b|make\s+(?:"# + pointer + #")\s"#
        + #"|(?:correct|fix|improve|check)\s+(?:the |my )?(?:grammar|spelling|english)\b"#
        + #"|(?:correct|fix|improve|check|edit|tidy(?: up)?|clean up)\s+(?:this|that|the|these|my)\s+"#
        + #"(?:text|paragraph|sentences?|draft|wording)\b)"#

    /// Words that show an instruction to be about a piece of writing.
    private static let aboutWriting = #"\b(?:explain|simplify|summari[sz]e|translate|rewrite|reword|rephrase|paraphrase|proofread"#
        + #"|sound|sounds|read|reads|mean|means|correct|grammatical|grammatically|polite|rude|formal|informal|casual"#
        + #"|bullet points?|bullets|list|table|points|paragraphs?|sentences?|email|e-mail|letter|message|note|summary"#
        + #"|headline|title|tweet|post|tense|voice|english|words|wording|tone|style|shorter|longer|simpler|clearer|grammar"#
        + #"|spelling|punctuation)\b"#

    /// "Reply", "respond" and "answer" as they are typed in a hurry too:
    /// "replay", "repaly", "responce".
    private static let replyVerb = #"(?:repl(?:y|ay|ey)|repaly|rpely|respond|answer|write\s+back|get\s+back)"#
    private static let replyNoun = #"(?:repl(?:y|ay|ey|ie)|repaly|rpely|respon[sc]e|reponse|answer)"#

    /// Whether a note of the writer's own asks for a reply to be written.
    /// The note is theirs, so the asking may stand anywhere in it.
    private static func asksForReply(_ note: String) -> Bool {
        let askings = [
            // The verb where an instruction has it: first, after a full
            // stop or a colon, or after "please", "to", "and".
            #"(?:^|[\n.!?;,:]\s*|\b(?:please|pls|plz|and|then|to|you|must|should|just|now|politely|kindly|quickly|lets|let's|let’s)\s+)"#
                + replyVerb + #"\b"#,
            // "Write a polite reply", "I need a response", "draft an answer".
            #"\b(?:write|draft|compose|prepare|give|need|want|send|make|create|generate|type)\b[^.!?\n]{0,40}?\b"#
                + replyNoun + #"\b"#,
            // "A reply to this", "the response saying".
            #"\b(?:an?|the|my)\s+(?:[a-z]+\s+){0,2}"# + replyNoun + #"\s+(?:to|saying|that|which|for)\b"#
        ]
        return askings.contains { matches(note, $0) }
    }

    /// Notes that hand over a draft of the writer's own to be put right:
    /// "polish my reply below", "here is my draft".
    private static let ownDraftNotes: [String] = [
        #"\b(?:polish|rewrite|fix|check|improve|correct|proofread|proof-read|edit|tidy|clean\s+up|rephrase|shorten|review)\b"#
            + #"[^.!?\n]{0,40}\b(?:my|this|the|our)\s+(?:[a-z]+\s+)?(?:"# + replyNoun
            + #"|draft|email|e-mail|mail|message|letter|note|text)\b"#,
        #"\b(?:this|here|below)\s+is\s+my\s+(?:[a-z]+\s+)?(?:draft|"# + replyNoun + #"|email|e-mail|mail|message|letter|note)\b"#,
        #"\bmy\s+(?:draft|"# + replyNoun + #")\b[^.!?\n]{0,20}\b(?:below|here|follows)\b"#
    ]

    /// A note that says what a reply should say: "say yes", "tell her
    /// Thursday suits me", "politely decline".
    private static let saysWhatToSay = #"^(?:(?:please|pls|plz|just|and|then|politely|kindly|ok|okay)[, ]+)*"#
        + #"(?:say|tell|ask|thank|decline|accept|agree|confirm|apologi[sz]e|inform|let\s+(?:him|her|them|the\s+\w+)\s+know"#
        + #"|refuse|invite|remind|congratulate|yes|no)\b"#

    /// The opening of a wish to have the reply just written changed.
    private static let changeLead = #"^(?:(?:please|pls|plz|can\s+you|could\s+you|also|and|now|but|ok|okay|then)[, ]+)*"#
        + #"(?:add|mention|include|remove|delete|drop|leave\s+out|take\s+out|cut|don[’']?t|do\s+not"#
        + #"|make\s+(?:it|this|that|the\s+(?:repl(?:y|ay)|response|answer|email|message|tone))|change|replace|use|sign|start"#
        + #"|begin|end|open|close|keep|shorten|lengthen|be\s|more\s|less\s|too\s|shorter|longer|firmer|softer|warmer"#
        + #"|politer|friendlier|simpler|say|tell\s+(?:him|her|them)|ask|thank\s+(?:him|her|them)|decline|accept|agree"#
        + #"|confirm|apologi[sz]e|invite|remind|no\s+need|without\s|with\s)"#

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

    /// "Summarise this", "sum it up in three lines", "tl;dr": an account of
    /// the text, which is an answer about it and not a shorter rewrite.
    private static let summaryLead = "^" + polite
        + #"(?:summari[sz]e|sum up|tl;?dr|(?:give me |write )?(?:a|the) (?:short |brief |quick )?summary(?: of)?)"#
        + "(?:\\s+" + pointer + ")?"
        + #"(?:\s+(?:for me|please|briefly|in (?:a |an |one |two |three |four |five |\d+ )?(?:lines?|sentences?|words?|points?|bullets?)))*\s*[.!]?$"#

    /// Leads that are nothing but a request to rework what follows.
    private static let restyleLeads: [(String, WritingMode)] = {
        let softly = "(?:much |a bit |a little |far |slightly )?"
        let end = #"(?:\s+please)?\s*[.!]?$"#
        let start = "^" + polite
        return [
            (
                start + "(?:(?:shorten|condense|trim|tighten)(?:\\s+" + pointer + ")?"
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
        // "I need an email to my landlord" is asked of the assistant. "I
        // need a reply by Friday" is said to whoever owes one, so it takes
        // someone the piece is for, or what it is to say.
        let someone = "(?:boss|manager|landlord|landlady|teacher|professor|tutor|lecturer|supervisor|client|customer|team"
            + "|colleagues?|friends?|wife|husband|partner|mother|father|mum|dad|parents|brother|sister|son|daughter"
            + "|neighbours?|neighbors?|doctor|dentist|gp|hr|bank|council|company|school|university|college|head|director"
            + "|supplier|agent|solicitor|lawyer|accountant|tenant|staff|recruiter|interviewer|host|guests?|students?"
            + "|class|group|department|editor|embassy|insurer|airline|hotel|shop|seller|buyer|employer|employees?)"
        let saying = "(?:thanking|asking|saying|telling|inviting|reminding|apologi[sz]ing|declining|accepting"
            + "|congratulating|wishing|requesting|informing|confirming|welcoming|explaining|announcing)"
        // "I want to write an email to my boss about leave" tells the
        // assistant what is needed. Said to "you", it tells a colleague
        // what the writer is busy with.
        let wishing = #"(?:i (?:want|need|would like|'d like|’d like|have) to (?![^\n]*\b(?:you|your)\b))?"#
        return "^" + polite + wishing
            + "(?:(?:write|draft|compose|prepare|create|give me|make me|type)\\s+(?:(?:me|us)\\s+)?(?:up\\s+)?"
            + "(?:(?:an?|some|the|my|\\d+|two|three)\\s+)?(?:" + describing + "\\s+){0,3}" + piece + "\\b"
            + "|an?\\s+(?:" + describing + "\\s+){0,3}" + piece + "\\s+" + purpose + "\\b"
            + "|i (?:need|want|would like|'d like|’d like)\\s+(?:an?|some)\\s+(?:" + describing + "\\s+){0,3}" + piece
            + "\\s+(?:" + saying + "\\b|(?:to|for)\\s+(?:my|our|the|a|an)\\s+(?:[a-z]+\\s+)?" + someone + "\\b)"
            // "Email to landlord about rent", "need mail for sick leave":
            // what is wanted, named in a hurry. Only for things that are
            // nothing but pieces of writing, and not "to me" or "to all".
            + "|(?:(?:i )?(?:need|want)\\s+)?(?:an?\\s+)?(?:" + describing + "\\s+){0,3}(?:thank[- ]you\\s+)?"
            + "(?:note|email|e-mail|mail|message|letter|memo|invitation|apology|reminder|announcement|cover letter"
            + "|complaint|speech|toast)\\s+(?:to|for)\\s+(?!(?:me|you|us|self|all|everyone|everybody)\\b)[a-z])"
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
