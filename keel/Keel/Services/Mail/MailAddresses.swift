import Foundation

/// Splits a To or Cc line into addresses. A comma inside a quoted name ("Lee, Sam" <sam@example.com>) isn't a break.
enum MailAddresses {
    static func split(_ line: String) -> [String] {
        var out: [String] = [], part = "", quoted = false, angled = false
        for c in line {
            if c == "\"" { quoted.toggle() }
            if !quoted, c == "<" { angled = true }
            if !quoted, c == ">" { angled = false }
            if !quoted, !angled, c == "," || c == ";" || c.isNewline { out.append(part); part = ""; continue }
            part.append(c)
        }
        out.append(part)
        // A lone quote mark would swallow the rest of the line: split it plainly instead.
        if quoted { out = line.split(whereSeparator: { ",;\n".contains($0) }).map(String.init) }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
