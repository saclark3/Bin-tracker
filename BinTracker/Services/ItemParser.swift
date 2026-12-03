import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// One item read out of an Easy Add voice note, shown for review before saving.
struct ParsedItem: Identifiable, Hashable {
    var id = UUID()
    var name: String
    var quantity: Int
}

/// What Easy Add understood from a voice note.
struct ParsedNote {
    /// Bin ID the speaker named ("bin 12", "box G4"), normalized like `BinCode.lookupKey`.
    var binCode: String?
    var items: [ParsedItem]
    /// True when Apple's on-device language model did the item split.
    var usedSmartModel = false
}

/// Turns a spoken description like "Bin 12: three extension cords, a hammer and two boxes of screws"
/// into separate items. Everything runs on the device: Apple's on-device model (iOS 26 with Apple
/// Intelligence) when it's available, otherwise the rule-based reader below.
enum ItemParser {
    /// - Parameter knownCodes: the household's bin codes, so "bin xmas" or a bare "G4" can be recognized.
    static func parse(_ text: String, knownCodes: [String]) async -> ParsedNote {
        let rules = parseWithRules(text, knownCodes: knownCodes)
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), let smart = await SmartItemParser.parse(text) {
            // The rule-based bin match is exact, so prefer it; fall back to what the model heard.
            let modelCode = smart.binCode.map(BinCode.lookupKey).flatMap { $0.isEmpty ? nil : $0 }
            return ParsedNote(binCode: rules.binCode ?? modelCode,
                              items: merged(smart.items.isEmpty ? rules.items : smart.items),
                              usedSmartModel: !smart.items.isEmpty)
        }
        #endif
        return rules
    }

    // MARK: - Rule-based reader

    static func parseWithRules(_ raw: String, knownCodes: [String]) -> ParsedNote {
        let known = Set(knownCodes.map(BinCode.normalize))
        var text = " " + digitizeNumberWords(raw) + " "

        // 1. Find and remove the bin reference.
        var binCode: String?
        if let found = findBinReference(in: text, known: known) {
            binCode = found.code
            text.replaceSubrange(found.range, with: " , ")
        }

        // 2. Split into pieces on punctuation and joining words.
        let pieces = split(text)

        // 3. Read a quantity and a name from each piece.
        var items: [ParsedItem] = []
        for piece in pieces {
            if let item = readItem(piece) { items.append(item) }
        }
        return ParsedNote(binCode: binCode, items: merged(items))
    }

    /// Combines repeats ("a hammer … another hammer") into one row.
    static func merged(_ items: [ParsedItem]) -> [ParsedItem] {
        var result: [ParsedItem] = []
        for item in items {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if let i = result.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                result[i].quantity += item.quantity
            } else {
                result.append(ParsedItem(name: name, quantity: max(1, item.quantity)))
            }
        }
        return result
    }

    private static let containerWords = "bin|box|tote|crate|container|tub"

    /// Looks for "bin 12", "into box B 7", "tote number 4", "bin xmas", or a bare known code like "G4".
    private static func findBinReference(in text: String, known: Set<String>) -> (code: String, range: Range<String.Index>)? {
        let lead = #"(?:\b(?:put|putting|add|adding|goes|going|packing|pack)\s+)?(?:\b(?:in|into|inside|to|for|in to|on)\s+)?(?:\bthe\s+)?"#

        // "bin 12", "bin B12", "bin B-12", "box number 4"
        let numbered = lead + #"\b(?:"# + containerWords + #")\b\s*(?:number|num|no\.?|#)?\s*"#
            + #"((?!(?:of|or|on|in|to|at|for|and|is|has)\b)[a-z]{1,3})?\s?-?\s?(\d{1,4})\b"#
        for match in matches(numbered, in: text) {
            let letters = substring(text, match.range(at: 1)).uppercased()
            let digits = substring(text, match.range(at: 2))
            var code = BinCode.lookupKey(letters + digits)
            if !letters.isEmpty, !known.contains(code) {
                // "bin be 12" is really B12: if the letters don't make a known code, try the number alone.
                if known.contains(BinCode.lookupKey(digits)) {
                    code = BinCode.lookupKey(digits)
                } else if !known.isEmpty, letters.count > 1 {
                    continue   // probably not a bin ID ("box ab 3"); keep looking
                }
            }
            if let range = Range(match.range, in: text) { return (code, range) }
        }

        // "bin xmas" when XMAS is a real bin code.
        let worded = lead + #"\b(?:"# + containerWords + #")\s+([a-z0-9]{1,8})\b"#
        for match in matches(worded, in: text) {
            let word = BinCode.normalize(substring(text, match.range(at: 1)))
            if known.contains(word), let range = Range(match.range, in: text) { return (word, range) }
        }

        // A bare known code like "G4" or "B12" written as its own word.
        for match in matches(#"\b([A-Za-z]{1,3})\s?-?\s?(\d{1,4})\b"#, in: text, caseInsensitive: false) {
            let letters = substring(text, match.range(at: 1))
            guard letters == letters.uppercased() else { continue }
            let code = BinCode.normalize(letters + substring(text, match.range(at: 2)))
            if known.contains(code), let range = Range(match.range, in: text) { return (code, range) }
        }
        return nil
    }

    private static func split(_ text: String) -> [String] {
        let separators = #"[,;.!?\n:]|\b(?:and also|and then|and|plus|also|then|as well as|along with)\b"#
        guard let regex = try? NSRegularExpression(pattern: separators, options: [.caseInsensitive]) else { return [text] }
        let marked = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                    withTemplate: "\u{1F}")
        return marked.split(separator: "\u{1F}").map(String.init)
    }

    /// Words that open a sentence but aren't part of an item ("I'm adding", "there are", "some").
    private static let leadingFiller: [String] = [
        "okay", "ok", "so", "um", "uh", "and", "now",
        "i'm adding", "i am adding", "we're adding", "i'm putting", "i am putting", "we're putting",
        "i'm packing", "i am packing", "adding", "add", "putting", "put", "packing", "pack",
        "this has", "it has", "this one has", "it's got", "it has got", "this bin has", "this box has",
        "there are", "there is", "there's", "here are", "here is", "here's", "we have", "we've got",
        "i have", "i've got", "contains", "it contains", "includes", "including", "inside is", "inside are",
        "in here is", "in here are", "in it", "in this bin", "in this box", "into this bin", "into this box",
        "in here", "into here", "inside", "going in", "goes in", "goes", "going", "is", "are",
        "a bunch of", "bunch of", "lots of", "a lot of", "a few", "a handful of", "several", "some",
        "various", "assorted", "many", "the", "my", "our", "his", "her", "their", "of",
    ]

    private static let trailingFiller: [String] = [
        "in it", "in there", "in here", "inside", "in the bin", "in the box", "in this bin", "in this box",
        "too", "as well", "also", "please", "for now",
    ]

    /// Pieces that are just talk, not items.
    private static let ignoredPieces: Set<String> = [
        "that's it", "that is it", "that's all", "that is all", "done", "i'm done", "nothing else",
        "that's everything", "that is everything", "okay", "ok", "um", "uh", "so", "yeah", "yes", "no",
    ]

    /// Phrases at the start of a piece that set its quantity.
    private static let quantityPhrases: [(String, Int)] = [
        ("a couple of", 2), ("a couple", 2), ("couple of", 2), ("a pair of", 1), ("a dozen", 12),
        ("dozen", 12), ("half a dozen", 6), ("a single", 1), ("single", 1), ("another", 1),
        ("an", 1), ("a", 1),
    ]

    private static func readItem(_ piece: String) -> ParsedItem? {
        var s = piece.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !s.isEmpty, !ignoredPieces.contains(s) else { return nil }

        // Strip leading filler repeatedly ("so I'm adding some ...").
        var changed = true
        while changed {
            changed = false
            for word in leadingFiller where s == word || s.hasPrefix(word + " ") {
                s = String(s.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
                changed = true
                break
            }
        }

        var quantity = 1
        if let first = s.split(separator: " ").first, let n = Int(first), n > 0 {
            quantity = min(n, 9999)
            s = String(s.dropFirst(first.count)).trimmingCharacters(in: .whitespaces)
        } else {
            for (phrase, n) in quantityPhrases where s == phrase || s.hasPrefix(phrase + " ") {
                quantity = n
                s = String(s.dropFirst(phrase.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        // "x 3" / "times 3" said after the name.
        if let match = matches(#"\s+(?:x|times)\s*(\d{1,4})$"#, in: s).first, let n = Int(substring(s, match.range(at: 1))),
           let range = Range(match.range, in: s) {
            quantity = max(1, n)
            s.removeSubrange(range)
        }
        if s.hasPrefix("of ") { s = String(s.dropFirst(3)) }

        changed = true
        while changed {
            changed = false
            for word in trailingFiller where s.hasSuffix(" " + word) {
                s = String(s.dropLast(word.count + 1))
                changed = true
                break
            }
        }

        s = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        guard !s.isEmpty, !ignoredPieces.contains(s), s.count <= 80 else { return nil }
        return ParsedItem(name: s.prefix(1).uppercased() + s.dropFirst(), quantity: quantity)
    }

    // MARK: - Number words

    private static let ones: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15,
        "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// "twenty five" → "25", "three" → "3". Speech recognition usually writes digits already.
    static func digitizeNumberWords(_ text: String) -> String {
        let pattern = #"\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[\s-]+(one|two|three|four|five|six|seven|eight|nine))?\b|\b(zero|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            var value = 0
            if match.range(at: 1).location != NSNotFound {
                value = tens[substring(text, match.range(at: 1)).lowercased()] ?? 0
                if match.range(at: 2).location != NSNotFound {
                    value += ones[substring(text, match.range(at: 2)).lowercased()] ?? 0
                }
            } else {
                value = ones[substring(text, match.range(at: 3)).lowercased()] ?? 0
            }
            if let range = Range(match.range, in: result) { result.replaceSubrange(range, with: String(value)) }
        }
        return result
    }

    // MARK: - Regex helpers

    private static func matches(_ pattern: String, in text: String, caseInsensitive: Bool = true) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    private static func substring(_ text: String, _ range: NSRange) -> String {
        guard range.location != NSNotFound, let r = Range(range, in: text) else { return "" }
        return String(text[r])
    }
}

// MARK: - Apple's on-device model (iOS 26+, Apple Intelligence devices)

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct GeneratedBinContents {
    @Guide(description: "The bin ID the speaker said the items go into, such as B12 or G4. Empty if no bin ID was said.")
    var binCode: String
    @Guide(description: "Every separate item or kind of item being put into the bin, in the order mentioned.")
    var items: [GeneratedItem]
}

@available(iOS 26.0, *)
@Generable
struct GeneratedItem {
    @Guide(description: "Short item name without the count, starting with a capital letter, e.g. 'Extension cord' or 'Christmas lights'.")
    var name: String
    @Guide(description: "How many of this item. 1 if no number was said.")
    var quantity: Int
}

@available(iOS 26.0, *)
enum SmartItemParser {
    static func parse(_ text: String) async -> (binCode: String?, items: [ParsedItem])? {
        guard case .available = SystemLanguageModel.default.availability else { return nil }
        let session = LanguageModelSession(instructions: """
            You read a short spoken note from someone packing a storage bin at home and list what is going into it.
            Split the note into separate physical items. Keep a multi-word thing together when it is one object \
            ("salt and pepper shakers", "pots and pans set" stay whole). Put counts in quantity, not in the name \
            ("three extension cords" is name "Extension cord", quantity 3; "a dozen eggs" is quantity 12). \
            "A pair of gloves" is name "Pair of gloves", quantity 1. Drop filler talk such as "I'm adding", \
            "that's it", or "into bin 12". Never invent items that weren't said.
            """)
        do {
            let prompt: String = "Note: \(text)"
            let response = try await session.respond(to: prompt, generating: GeneratedBinContents.self)
            let content = response.content
            let items = content.items.compactMap { item -> ParsedItem? in
                let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                guard !name.isEmpty else { return nil }
                return ParsedItem(name: name.prefix(1).uppercased() + name.dropFirst(), quantity: min(max(1, item.quantity), 9999))
            }
            let code = content.binCode.trimmingCharacters(in: .whitespacesAndNewlines)
            return (code.isEmpty ? nil : code, items)
        } catch {
            return nil
        }
    }
}
#endif
