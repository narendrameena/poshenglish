import AppKit
import Foundation

/// Reads past slips of the keyboard in the words that say what is wanted.
///
/// Whether a message typed into the Rewrite tab is an instruction is told
/// by a few words in it: "write", "translate", "shorter", "what", "reply".
/// Typed in a hurry they come out as "wrtie", "trasnlate", "shortr", "waht"
/// and "replay", and an instruction that is not recognised is taken for
/// text to polish, which is not what was asked. So before a message is read
/// for what it asks, each word in it that is no word of English but is a
/// slip away from one of those words is read as that word.
///
/// This is for reading only. Nothing is changed in what the writer typed:
/// what is polished, and what the model is given, is their text as it
/// stands. A name such as "Tony" is one letter from "tone", and must never
/// be rewritten on the strength of that.
enum HurriedTyping {
    /// `typed` with the words that instructions are recognised by put
    /// right: "writ a emial" reads as "write a email", "trasnlate to hidni"
    /// as "translate to hindi". Everything else is left exactly as it is.
    ///
    /// A word is only put right when the dictionary does not know it, so
    /// "form" is never read as "from". The dictionary can be asked on the
    /// main thread alone; anywhere else, only the short forms that need no
    /// dictionary ("pls", "u", "thx") are read.
    static func steadied(_ typed: String) -> String {
        guard !typed.isEmpty else { return typed }
        // Only the opening stretch of a message is read for instructions.
        let head = typed.prefix(longest)
        let tail = typed.dropFirst(longest)
        var result = ""
        result.reserveCapacity(head.utf8.count + 16)
        var word = ""
        var opening = true
        var checked = 0

        func finish() {
            guard !word.isEmpty else { return }
            defer { word = "" }
            let low = word.lowercased()
            var read: String?
            if let slip = shortForms[low] {
                read = slip
            } else if opening, let slip = slipsAtTheStart[low] {
                read = slip
            } else if word.utf8.count == word.count, !known.contains(low), let near = nearest(low), checked < 60 {
                checked += 1
                // Asked as it was typed: a name with its capital is known, and left alone.
                if !isWord(word) {
                    read = near
                }
            }
            result += read ?? word
            if !courtesies.contains(low) {
                opening = false
            }
        }

        for character in head {
            if character.isLetter {
                word.append(character)
            } else {
                finish()
                result.append(character)
            }
        }
        finish()
        return tail.isEmpty ? result : result + String(tail)
    }

    /// How much of a message is read: a note beside something pasted is
    /// never longer than this.
    private static let longest = 1_600

    // MARK: - The dictionary

    /// Whether the system's British dictionary knows `word`, as it was
    /// typed or with a capital: "lisa" is "Lisa" typed in a hurry, and is
    /// not to be read as "list". Off the main thread the dictionary cannot
    /// be asked, and every word is taken to be one.
    private static func isWord(_ word: String) -> Bool {
        guard Thread.isMainThread else { return true }
        return MainActor.assumeIsolated {
            func known(_ spelling: String) -> Bool {
                NSSpellChecker.shared.checkSpelling(
                    of: spelling,
                    startingAt: 0,
                    language: "en_GB",
                    wrap: false,
                    inSpellDocumentWithTag: 0,
                    wordCount: nil
                ).location == NSNotFound
            }
            if known(word) {
                return true
            }
            let capital = word.prefix(1).uppercased() + word.dropFirst().lowercased()
            return capital != word && known(capital)
        }
    }

    // MARK: - The nearest word

    /// The one word instructions are recognised by that `token` is a slip
    /// away from, if there is exactly one such word.
    ///
    /// A slip is a letter left out, put in or mistyped, or two letters next
    /// to each other in the wrong order. Words of six letters and more may
    /// have two slips. A word of three letters is only put right when two
    /// of its letters have changed places, since so short a word is one
    /// letter away from too many others. Only letters that have changed
    /// places may touch the first letter: the first letter of a word is
    /// seldom mistyped, and a name seldom shares it.
    static func nearest(_ token: String) -> String? {
        let letters = Array(token.utf8)
        let count = letters.count
        guard count >= 3, count <= 16 else { return nil }
        if count == 3 {
            let found = knownLetters.filter { $0.count == 3 && isSwap(letters, $0) }
            return found.count == 1 ? String(decoding: found[0], as: UTF8.self) : nil
        }
        let limit = count <= 5 ? 1 : 2
        var best: [[UInt8]] = []
        var least = limit + 1
        for candidate in knownLetters where candidate.count >= 4 && abs(candidate.count - count) <= limit {
            let swap = isSwap(letters, candidate)
            guard swap || candidate[0] == letters[0] else { continue }
            let apart = swap ? 1 : distance(letters, candidate, limit: limit)
            guard apart <= limit else { continue }
            if apart < least {
                best = [candidate]
                least = apart
            } else if apart == least {
                best.append(candidate)
            }
        }
        if best.count > 1 {
            // Letters in the wrong order are the commonest slip of all.
            let swaps = best.filter { isSwap(letters, $0) }
            if swaps.count == 1 {
                best = swaps
            } else {
                let ends = best.filter { $0.last == letters.last }
                if ends.count == 1 {
                    best = ends
                }
            }
        }
        return best.count == 1 ? String(decoding: best[0], as: UTF8.self) : nil
    }

    /// Whether `a` is `b` with two letters next to each other changed round.
    private static func isSwap(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var first = -1
        var differing = 0
        for index in 0..<a.count where a[index] != b[index] {
            differing += 1
            if differing == 1 {
                first = index
            } else if differing == 2 {
                guard index == first + 1, a[first] == b[index], a[index] == b[first] else { return false }
            } else {
                return false
            }
        }
        return differing == 2
    }

    /// How many slips apart two words are, or `limit + 1` when it is more
    /// than `limit`. A slip is a letter put in, left out or changed, or two
    /// neighbouring letters changed round.
    private static func distance(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int {
        if abs(a.count - b.count) > limit {
            return limit + 1
        }
        var beforeLast: [Int] = []
        var last = Array(0...b.count)
        for i in 1...a.count {
            var row = [Int](repeating: 0, count: b.count + 1)
            row[0] = i
            var least = row[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var value = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    value = min(value, beforeLast[j - 2] + 1)
                }
                row[j] = value
                least = min(least, value)
            }
            if least > limit {
                return limit + 1
            }
            beforeLast = last
            last = row
        }
        return last[b.count]
    }

    // MARK: - The words

    /// Short forms, and a few words that are words but, in a message typed
    /// here, are slips: "replay" for "reply", "summery" for "summary".
    private static let shortForms: [String: String] = [
        "wat": "what", "wht": "what", "wats": "whats", "whts": "whats", "hw": "how", "hwo": "how", "wich": "which",
        "u": "you", "ur": "your", "plz": "please", "pls": "please", "giv": "give", "gimme": "give me",
        "thx": "thanks", "thnx": "thanks", "thanx": "thanks", "tnx": "thanks", "thnks": "thanks", "thnk": "thank",
        "thanku": "thank you", "ty": "thank you", "msg": "message", "txt": "text", "abt": "about", "frm": "from",
        "ned": "need", "snd": "send", "hlp": "help", "wnt": "want", "tht": "that", "ths": "this", "tak": "take",
        "mak": "make", "replay": "reply", "summery": "summary"
    ]

    /// Words that are words, but as the first word typed are slips: "writ a
    /// letter", "tel me".
    private static let slipsAtTheStart: [String: String] = [
        "writ": "write", "wright": "write", "rite": "write", "wot": "what", "tel": "tell", "ad": "add"
    ]

    /// Words that may stand before the first word of an instruction.
    private static let courtesies: Set<String> = [
        "please", "pls", "plz", "hey", "hi", "hello", "ok", "okay", "so", "and", "also", "now", "can", "could",
        "would", "will", "you", "u", "kindly", "just", "i", "need", "want", "to", "help", "me"
    ]

    /// The words an instruction is recognised by.
    private static let known: Set<String> = Set(
        """
        write draft compose prepare create make generate produce give tell show teach help list suggest recommend \
        brainstorm name explain define describe compare translate summarise summarize rewrite rephrase reword \
        paraphrase proofread simplify calculate convert shorten condense trim tighten polish correct fix improve \
        check edit tidy clean reply respond answer say ask thank decline accept agree confirm apologise apologize \
        inform refuse invite remind congratulate add mention include remove delete drop leave take cut change \
        replace use sign start begin end open close keep lengthen review find extract analyse analyze rate count \
        send turn \
        email mail message note letter response refusal apology invitation reminder announcement summary plan \
        outline paragraph sentence sentences subject caption title headline speech toast poem story joke essay \
        post tweet text cover introduction intro agenda description slogan names question questions example \
        examples idea ideas option options way ways version versions alternative alternatives synonym synonyms \
        phrase phrases word words tip tips template checklist script statement memo complaint request update \
        notice greeting comment document following below above points bullets lines \
        shorter concise briefer brief succinct formal formally professional professionally friendlier friendly \
        warmer casual nicer softer kinder polite politely posh better differently another firmer simpler longer \
        politer more less tone style manner british english proper good short quick nice firm kind warm positive \
        courteous simple suitable \
        what whats which who whom whose why how when where does could would should will can you your please \
        kindly this that these the into about between with without from want need like saying telling asking \
        thanking inviting reminding declining accepting wishing requesting informing confirming welcoming \
        explaining announcing and then just now also but not for \
        mean means meaning meant said spell spelt spelled spelling pronounce pronunciation phrased wording \
        grammar grammatical tense plural singular verb noun adjective adverb preposition article comma \
        apostrophe punctuation idiom antonym opposite american informal rude incorrect difference translation \
        abbreviation acronym capital capitalise hyphen pronoun conjunction clause passive subjunctive \
        conditional present perfect past vocabulary proverb slang definition population formula \
        hindi french spanish german italian portuguese arabic japanese chinese mandarin korean russian dutch \
        turkish urdu bengali punjabi tamil telugu marathi gujarati greek swedish thai vietnamese indonesian \
        ukrainian hebrew persian latin \
        meeting call appointment tomorrow today tonight yesterday weekend monday tuesday wednesday thursday \
        friday saturday sunday week deadline order delivery invoice payment refund booking booked room office \
        report file attachment slides presentation project flight train ticket parcel package shipment lunch \
        dinner arrive arrived \
        thanks cheers great lovely brilliant okay hello regards sincerely wishes yours dear morning afternoon \
        evening sorry
        """
        .split(separator: " ")
        .map(String.init)
    )

    /// The same words as letters, longest list walked once per unknown word.
    private static let knownLetters: [[UInt8]] = known.sorted().map { Array($0.utf8) }
}
