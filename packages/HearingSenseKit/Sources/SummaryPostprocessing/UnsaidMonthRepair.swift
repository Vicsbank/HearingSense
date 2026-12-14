import Foundation

/// Window 10: a month name the recap put on a day that was said without one, taken out of the
/// statement: "Tuesday, October 4th" for "Tuesday the fourth" becomes "Tuesday, 4th". Without it
/// the unsaid month is an invented value, and the grounder removes the whole statement with the
/// facts around it.
///
/// Fail closed: the month goes only when every condition below holds; otherwise the statement is
/// unchanged. Nothing is added or replaced; every other character stays.
/// - Form: a weekday, an optional comma, the month name, and the day as digits with "st", "nd",
///   "rd" or "th" ("Tuesday, October 4th"). Without the weekday or the ending the rest would not
///   read as a date ("on 4th", "Tuesday, 4"), so those stay.
/// - The month was said nowhere: no line has a date or month value of it, nor its name or its
///   abbreviation as a word (so "may" anywhere keeps "May").
/// - The day was said: some line has that day as an ordinal or a date.
/// - Afterwards every value of the statement is one it had (the month aside).
///
/// Pure and in memory: nothing here is stored or logged.
public enum UnsaidMonthRepair {
    /// `statement` without each month name that `transcript` does not carry for its said day;
    /// every other character unchanged. The statement itself when nothing qualifies.
    public static func repaired(_ statement: String, transcript: AnalyzedTranscript,
                                normalizer: EnglishNormalizer = EnglishNormalizer()) -> String
    {
        guard statement.contains(where: { $0.isASCII && $0.isNumber }),
              let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        else { return statement }
        var deletions: [Range<String.Index>] = []
        for match in expression.matches(in: statement, range: NSRange(statement.startIndex..., in: statement)) {
            guard let monthRange = Range(match.range(at: 3), in: statement), let gap = Range(match.range(at: 4), in: statement),
                  let dayRange = Range(match.range(at: 5), in: statement), let day = Int(statement[dayRange]), (1 ... 31).contains(day),
                  let month = EnglishNormalizer.months[statement[monthRange].lowercased()],
                  isUnsaid(month: month, day: day, in: transcript)
            else { continue }
            deletions.append(monthRange.lowerBound ..< gap.upperBound)
        }
        guard !deletions.isEmpty else { return statement }
        let result = EditBoundary.removing(deletions, from: statement)
        // Only month names are gone: every value left is one the statement had.
        let before = normalizer.values(in: statement), after = normalizer.values(in: result)
        guard after.allSatisfy({ value in before.contains { $0.isCompatible(with: value) } }) else { return statement }
        return result
    }

    /// Groups: 1 weekday, 2 comma and space, 3 month, 4 space, 5 day, 6 ordinal ending.
    static let pattern = [
        #"(?<![\p{L}])("#, EnglishNormalizer.weekdays.keys.filter { !$0.hasSuffix("s") }.sorted().joined(separator: "|"),
        #")(,?\s+)("#, EnglishNormalizer.months.keys.sorted().joined(separator: "|"), #")(\s+)(\d{1,2})(st|nd|rd|th)(?![\p{L}\p{N}])"#,
    ].joined()

    /// The month was said nowhere, and the day was.
    static func isUnsaid(month: Int, day: Int, in transcript: AnalyzedTranscript) -> Bool {
        let names = Set(EnglishNormalizer.months.filter { $0.value == month }.map(\.key)
            + EnglishNormalizer.monthAbbreviations.filter { $0.value == month }.map(\.key))
        var daySaid = false
        for line in transcript.lines {
            if line.containsWord(in: names) { return false }
            for value in line.values {
                for reading in value.readings {
                    switch reading {
                    case let .month(said) where said == month: return false
                    case let .date(said?, _) where said == month: return false
                    case let .date(_, said) where said == day: daySaid = true
                    case let .ordinal(said) where said == day: daySaid = true
                    default: break
                    }
                }
            }
        }
        return daySaid
    }
}
