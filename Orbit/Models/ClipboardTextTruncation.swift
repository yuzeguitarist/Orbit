import Foundation

nonisolated enum ClipboardTextTruncation {
    /// Collapses whitespace exactly like `components(separatedBy: .whitespacesAndNewlines)`
    /// followed by `joined(separator: " ")`, but only materializes the prefix that can be displayed.
    static func truncate(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }

        let scalars = text.unicodeScalars
        var output = ""
        output.reserveCapacity(limit + 3)
        var outputCount = 0
        var hasToken = false
        var needsSpace = false
        var tokenStart: String.Index?

        func finish() -> String {
            guard outputCount > limit else { return output }
            return String(output.prefix(limit)) + "..."
        }

        func appendToken(_ token: Substring) {
            if needsSpace {
                output.append(" ")
                outputCount += 1
                needsSpace = false
            }
            guard outputCount <= limit else {
                hasToken = true
                return
            }
            let needed = limit + 1 - outputCount
            let part = token.prefix(needed)
            output.append(contentsOf: part)
            outputCount += part.count
            hasToken = true
        }

        func appendUnbrokenTokenPrefixIfEnough(at start: String.Index) -> Bool {
            let spaceCost = needsSpace ? 1 : 0
            let needed = limit + 1 - outputCount - spaceCost
            guard needed > 0,
                  let end = text.index(start, offsetBy: needed, limitedBy: text.endIndex) else { return false }
            let prefix = text[start..<end]
            guard !prefix.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains) else { return false }

            if needsSpace {
                output.append(" ")
                outputCount += 1
                needsSpace = false
            }
            output.append(contentsOf: prefix)
            outputCount += prefix.count
            hasToken = true
            return outputCount > limit
        }

        var index = scalars.startIndex
        while index < scalars.endIndex {
            if CharacterSet.whitespacesAndNewlines.contains(scalars[index]) {
                if let start = tokenStart {
                    appendToken(text[start..<index])
                    tokenStart = nil
                    if outputCount > limit { return finish() }
                }
                if hasToken { needsSpace = true }
            } else if tokenStart == nil {
                tokenStart = index
                if appendUnbrokenTokenPrefixIfEnough(at: index) { return finish() }
            }
            index = scalars.index(after: index)
        }

        if let start = tokenStart {
            appendToken(text[start..<scalars.endIndex])
        }
        return finish()
    }
}
