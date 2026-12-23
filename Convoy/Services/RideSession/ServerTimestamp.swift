import Foundation

/// Parses the timestamps PostgREST returns for `timestamptz` columns.
/// Postgres sends microseconds ("2026-12-22T10:41:52.123456+00:00") unless the value has none,
/// and a plain `ISO8601DateFormatter` rejects fractional seconds, so both forms are tried.
nonisolated enum ServerTimestamp {
    static func parse(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let d = fractional().date(from: raw) ?? whole().date(from: raw) { return d }
        // Postgres can also use a space instead of "T" and an hour-only offset ("+00").
        var s = raw.replacingOccurrences(of: " ", with: "T")
        if let r = s.range(of: #"[+-]\d{2}$"#, options: .regularExpression) { s.replaceSubrange(r, with: s[r] + ":00") }
        return fractional().date(from: s) ?? whole().date(from: s)
    }

    private static func fractional() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }

    private static func whole() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }
}
