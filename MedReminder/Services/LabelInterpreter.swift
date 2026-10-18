import Foundation

struct ParsedLabel: Equatable {
    var name = ""
    var strength = ""
    var instructions = ""
    var frequency: Frequency?       // nil = could not tell; the user must choose
    var relation: MealRelation = .none
    var quantity: Int?
    var fillDate: Date?
}

protocol LabelInterpreter {
    func interpret(_ ocrText: String) async -> ParsedLabel
}

// MARK: - On-device rule-based parser (default; label text never leaves the phone)

struct RuleBasedInterpreter: LabelInterpreter {
    func interpret(_ ocrText: String) async -> ParsedLabel { parse(ocrText) }

    func parse(_ text: String) -> ParsedLabel {
        var result = ParsedLabel()
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        (result.name, result.strength) = nameAndStrength(lines)
        result.instructions = instructions(lines)

        // Sig text: prefer the instruction lines, fall back to everything.
        let sigSource = result.instructions.isEmpty ? text : result.instructions
        let sig = normalize(sigSource)
        result.frequency = frequency(in: sig)
        result.relation = relation(in: sig)

        let flat = text.replacingOccurrences(of: "\n", with: "  ")
        if let q = Self.capture(#"(?:qty|quantity|dispense[d]?)\s*[:#]?\s*(\d{1,4})"#, in: flat) {
            result.quantity = Int(q[1])
        }
        result.fillDate = fillDate(in: flat)
        return result
    }

    // MARK: Parts

    private func normalize(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"(?<=[a-z])\.(?=[a-z])"#, with: "", options: .regularExpression) // q.i.d. -> qid
    }

    private func has(_ pattern: String, _ s: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func frequency(in sig: String) -> Frequency? {
        if has(#"\bprn\b|as needed|when needed|if needed"#, sig) { return .asNeeded }
        // Schedules longer than a day ("once weekly", "every other day") are not supported; reading
        // them as once daily would be a guess, so leave the frequency for the patient to choose.
        if has(#"\bweekly\b|\bmonthly\b|(?:once|one time|1\s*time|each|every|per|a)\s+(?:a\s+)?(?:week|month)\b|every other day|\bqod\b|alternate days|every\s+\d+\s+days"#, sig) {
            return nil
        }

        let hours = Self.capture(#"every\s+(\d{1,2})(?:\s*(?:-|to)\s*\d{1,2})?\s*(?:hours?|hrs?)"#, in: sig)
            ?? Self.capture(#"\bq\s?(\d{1,2})\s?h\b"#, in: sig)
        if let h = hours.flatMap({ Int($0[1]) }) {
            return (3...24).contains(h) ? .everyHours(h) : nil
        }

        if has(#"\b(?:four|4)\s*(?:times|x)|\bqid\b"#, sig) { return .timesDaily(4) }
        if has(#"\b(?:three|3)\s*(?:times|x)|\btid\b"#, sig) { return .timesDaily(3) }
        if has(#"\btwice\b|\b(?:two|2)\s*(?:times|x)|\bbid\b"#, sig) { return .timesDaily(2) }
        // Any other explicit count ("5 times daily") must not fall through to the "daily" rule below.
        if has(#"\b(?:[05-9]|\d{2,}|five|six|seven|eight|nine|ten)\s*(?:times|x)\b"#, sig) { return nil }
        if has(#"bedtime|at night|\bhs\b|nightly|every night|every evening"#, sig) { return .bedtime }
        if has(#"\bonce\b|\bone time\b|\b1\s*(?:time|x)\b|\bdaily\b|every day|each day|every morning|\bqd\b|\bqam\b"#, sig) {
            return .timesDaily(1)
        }
        return nil
    }

    func relation(in sig: String) -> MealRelation {
        let meal = #"(?:a\s+)?(?:meals?|eating|food|breakfast|lunch|dinner|eat)"#
        if has(#"with or without"#, sig) { return .none }
        if has("before\\s+\(meal)|empty stomach|(?:30|45|60|an?)\\s*(?:minutes?|mins?|hour)\\s+before", sig) { return .before }
        if has("after\\s+\(meal)", sig) { return .after }
        if has("with\\s+(?:a\\s+)?(?:meals?|food|breakfast|lunch|dinner|milk)", sig) { return .with }
        return .none
    }

    private func nameAndStrength(_ lines: [String]) -> (String, String) {
        let strength = #"(\d+(?:\.\d+)?\s?(?:mg|mcg|g|ml|iu|units?)(?:\s*/\s*\d*\s*(?:ml|tab))?)"#
        let skip = #"^(take|use|apply|inhale|inject|rx|qty|refill|date|dr\b|discard)"#
        for line in lines where !has(skip, line) {
            if let m = Self.capture("^([A-Za-z][A-Za-z\\-' ]*?[A-Za-z])\\s+\(strength)\\b", in: line) {
                return (m[1].capitalized, m[2].lowercased())
            }
        }
        for line in lines where !has(skip, line) {
            if let m = Self.capture(strength, in: line) { return ("", m[1].lowercased()) }
        }
        return ("", "")
    }

    private func instructions(_ lines: [String]) -> String {
        let start = #"^(take|use|apply|inhale|inject|chew|swallow|place|insert|instill)\b"#
        guard let i = lines.firstIndex(where: { has(start, $0) }) else { return "" }
        let stop = #"qty|refill|rx|date|discard|pharmacy"#
        var out = [lines[i]]
        for line in lines.dropFirst(i + 1).prefix(2) {
            if has(stop, line) { break }
            out.append(line)
        }
        return out.joined(separator: " ")
    }

    private func fillDate(in s: String) -> Date? {
        let raw = Self.capture(#"(?:date\s+filled|filled|fill\s+date|date)\s*[:\-]?\s*(\d{1,2}/\d{1,2}/\d{2,4})"#, in: s)?[1]
            ?? Self.capture(#"(\d{1,2}/\d{1,2}/\d{2,4})"#, in: s)?[1]
        guard let raw else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["M/d/yyyy", "M/d/yy"] {
            f.dateFormat = format
            if let d = f.date(from: raw) { return d }
        }
        return nil
    }

    static func capture(_ pattern: String, in s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map {
            let r = m.range(at: $0)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}

// MARK: - Optional LLM backend (via your own proxy; never ship an API key in the app)

/// POSTs {"text": "<ocr text>"} to `endpoint` and expects:
/// {"name","strength","instructions","frequency":"daily:2","mealRelation":"after","quantity":60,"fillDate":"2026-09-15"}
/// Falls back to the rule-based parser on any failure.
struct RemoteInterpreter: LabelInterpreter {
    let endpoint: URL
    let fallback: LabelInterpreter

    private struct Response: Decodable {
        var name: String?
        var strength: String?
        var instructions: String?
        var frequency: String?
        var mealRelation: String?
        var quantity: Int?
        var fillDate: String?
    }

    func interpret(_ ocrText: String) async -> ParsedLabel {
        do {
            var request = URLRequest(url: endpoint, timeoutInterval: 15)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["text": ocrText])
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let r = try JSONDecoder().decode(Response.self, from: data)

            var parsed = ParsedLabel()
            parsed.name = r.name ?? ""
            parsed.strength = r.strength ?? ""
            parsed.instructions = r.instructions ?? ""
            parsed.frequency = Self.frequency(from: r.frequency)
            parsed.relation = r.mealRelation.flatMap(MealRelation.init(rawValue:)) ?? .none
            parsed.quantity = r.quantity
            if let s = r.fillDate {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd"
                parsed.fillDate = f.date(from: s)
            }
            return parsed
        } catch {
            return await fallback.interpret(ocrText)
        }
    }

    /// Unknown or out-of-range values (e.g. "daily:0", "hours:2") become nil, so the patient
    /// must choose; they are never clamped into a schedule the label did not state.
    static func frequency(from raw: String?) -> Frequency? {
        raw.flatMap(Frequency.init(rawValue:)).flatMap { $0.isInRange ? $0 : nil }
    }
}

enum Interpreters {
    static var `default`: LabelInterpreter {
        let local = RuleBasedInterpreter()
        if let s = Bundle.main.object(forInfoDictionaryKey: "LabelProxyURL") as? String,
           !s.isEmpty, let url = URL(string: s) {
            return RemoteInterpreter(endpoint: url, fallback: local)
        }
        return local
    }
}
