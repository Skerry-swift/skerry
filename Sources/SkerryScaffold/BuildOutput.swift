/// What `skerry build` and `dev` show when `swift build` fails.
public enum BuildOutput {
    /// The compiler's errors, one line each. When the output has none in that form (a broken
    /// manifest or a linker error), all of it without the compiler's command lines.
    public static func errors(in output: String) -> String {
        let lines = output.split(separator: "\n").map(String.init)
        var seen: Set<String> = []
        // `file:line:column: error:`, possibly colored. SwiftPM repeats each one under its
        // source excerpt, where it does not start with the file.
        let diagnostics = lines.filter { line in
            let plain = line.replacing(/\u{1B}\[[0-9;]*m/, with: "")
            return plain.prefixMatch(of: #/[^ |].*?:\d+:\d+: (fatal )?error: /#) != nil && seen.insert(plain).inserted
        }
        if !diagnostics.isEmpty { return diagnostics.joined(separator: "\n") }
        var isCommand = false
        return lines.filter { line in
            defer { isCommand = line.hasPrefix("Failed frontend command:") }
            return !isCommand && !line.hasPrefix("Failed frontend command:") && !line.contains("Command line:")
        }.joined(separator: "\n")
    }
}
