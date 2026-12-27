import Foundation

struct JSONLRecord {
    enum Kind: Equatable {
        case object(keyCount: Int)
        case array(count: Int)
        case primitive(String)
        case invalid

        var badgeText: String {
            switch self {
            case .object(let count): return "{\(count)}"
            case .array(let count): return "[\(count)]"
            case .primitive(let type): return type
            case .invalid: return "Invalid JSON"
            }
        }

        var isInvalid: Bool {
            if case .invalid = self { return true }
            return false
        }
    }

    let lineNumber: Int
    let rawLine: String
    let kind: Kind
    let summaryChips: [(key: String, value: String)]
    let prettyText: String
}

struct JSONLPreviewState {
    var document: CodeDocument
    var records: [JSONLRecord]
    var totalPhysicalLinesLoaded: Int

    var invalidCount: Int {
        records.reduce(0) { $0 + ($1.kind.isInvalid ? 1 : 0) }
    }
}

enum JSONLPreview {
    private static let priorityKeys: [String] = [
        "role", "type", "level", "event", "method", "status",
        "model", "name", "id", "timestamp", "time", "created_at",
        "ts", "message", "msg", "title", "error"
    ]
    private static let maxRecordDisplayChars = 32_768
    static let maximumPreviewRecords = 4000
    private static let recordsPerChunk = 1000
    private static let autoExpandLimit = 25
    private static let autoExpandMaxChars = 4_000

    static func loadInitial(
        from url: URL,
        maxBytes: Int = CodeDocument.defaultChunkBytes
    ) -> JSONLPreviewState? {
        guard let document = try? CodeDocument.read(
            url, language: .json, maxBytes: maxBytes, offset: 0, alignToNewline: true,
            maxLines: recordsPerChunk
        ) else { return nil }
        let parsed = parseLines(document.text, startingLine: 1)
        return JSONLPreviewState(
            document: document,
            records: parsed.records,
            totalPhysicalLinesLoaded: parsed.consumedLines
        )
    }

    static func loadMore(
        from url: URL,
        state: JSONLPreviewState,
        maxBytes: Int = CodeDocument.defaultChunkBytes
    ) -> JSONLPreviewState? {
        guard state.document.isTruncated else { return state }
        let remaining = maximumPreviewRecords - state.totalPhysicalLinesLoaded
        guard remaining > 0 else { return state }
        guard let nextChunk = try? CodeDocument.read(
            url,
            language: .json,
            maxBytes: maxBytes,
            offset: UInt64(state.document.loadedBytes),
            alignToNewline: true,
            maxLines: min(remaining, recordsPerChunk),
            expectedVersion: state.document.sourceVersion
        ), let merged = try? state.document.appending(nextChunk) else { return nil }
        let parsed = parseLines(nextChunk.text, startingLine: state.totalPhysicalLinesLoaded + 1)
        return JSONLPreviewState(
            document: merged,
            records: state.records + parsed.records,
            totalPhysicalLinesLoaded: state.totalPhysicalLinesLoaded + parsed.consumedLines
        )
    }

    static func parseLines(_ text: String, startingLine: Int = 1) -> (records: [JSONLRecord], consumedLines: Int) {
        guard !text.isEmpty else { return ([], 0) }
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n"), !lines.isEmpty {
            lines.removeLast()
        }

        var records: [JSONLRecord] = []
        records.reserveCapacity(lines.count)
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            records.append(parseRecord(lineNumber: startingLine + idx, rawLine: trimmed))
        }
        return (records, lines.count)
    }

    private static func parseRecord(lineNumber: Int, rawLine: String) -> JSONLRecord {
        guard let data = rawLine.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return JSONLRecord(
                lineNumber: lineNumber,
                rawLine: rawLine,
                kind: .invalid,
                summaryChips: [],
                prettyText: rawLine
            )
        }

        let kind: JSONLRecord.Kind
        var chips: [(key: String, value: String)] = []

        if let dict = object as? [String: Any] {
            kind = .object(keyCount: dict.count)
            chips = extractSummaryChips(from: dict)
        } else if let array = object as? [Any] {
            kind = .array(count: array.count)
        } else if object is NSNull {
            kind = .primitive("null")
        } else if let num = object as? NSNumber {
            let isBool = CFGetTypeID(num) == CFBooleanGetTypeID()
            kind = .primitive(isBool ? "bool" : "number")
        } else if object is String {
            kind = .primitive("string")
        } else {
            kind = .primitive("value")
        }

        let prettyText: String
        if JSONSerialization.isValidJSONObject(object),
           let prettyData = try? JSONSerialization.data(
               withJSONObject: object,
               options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
           ),
           let formatted = String(data: prettyData, encoding: .utf8) {
            prettyText = formatted
        } else {
            prettyText = rawLine
        }

        return JSONLRecord(
            lineNumber: lineNumber,
            rawLine: rawLine,
            kind: kind,
            summaryChips: chips,
            prettyText: prettyText
        )
    }

    private static func extractSummaryChips(from dict: [String: Any]) -> [(key: String, value: String)] {
        var lowerMap: [String: String] = [:]
        lowerMap.reserveCapacity(dict.count)
        for key in dict.keys {
            let lowered = key.lowercased()
            if lowerMap[lowered] == nil {
                lowerMap[lowered] = key
            }
        }

        var result: [(key: String, value: String)] = []
        var usedKeys = Set<String>()

        for preferred in priorityKeys {
            guard result.count < 4 else { break }
            if let actualKey = lowerMap[preferred],
               let value = dict[actualKey],
               let short = shortScalarDescription(value) {
                result.append((key: actualKey, value: short))
                usedKeys.insert(actualKey)
            }
        }

        if result.count < 2 {
            for key in dict.keys.sorted() where !usedKeys.contains(key) {
                guard result.count < 3 else { break }
                if let value = dict[key], let short = shortScalarDescription(value) {
                    result.append((key: key, value: short))
                    usedKeys.insert(key)
                }
            }
        }

        return result
    }

    private static func shortScalarDescription(_ value: Any) -> String? {
        if let str = value as? String {
            let singleLine = str
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .trimmingCharacters(in: .whitespaces)
            guard !singleLine.isEmpty else { return nil }
            if singleLine.count > 44 {
                return String(singleLine.prefix(43)) + "…"
            }
            return singleLine
        }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        }
        if value is NSNull {
            return "null"
        }
        return nil
    }

    static func page(for url: URL, maxBytes: Int = CodeDocument.defaultChunkBytes) -> String? {
        guard let state = loadInitial(from: url, maxBytes: maxBytes) else { return nil }
        return renderHTML(for: state)
    }

    static func renderHTML(for state: JSONLPreviewState) -> String {
        var body = ""
        body.reserveCapacity(min(state.document.text.count * 2, 512 * 1024))

        let invalidNote = state.invalidCount > 0 ? " · \(state.invalidCount) invalid" : ""
        let truncationNote = state.document.isTruncated
            ? " · 已流式加载前 \(state.document.formattedByteProgress)"
            : " · \(state.document.formattedByteProgress)"
        body += "<div class=\"banner\">JSONL · \(state.records.count) 条记录\(invalidNote)\(truncationNote)</div>"

        if state.records.isEmpty {
            body += "<div class=\"empty\">文件为空或暂无可显示的 JSON 行。</div>"
        } else {
            for (index, record) in state.records.enumerated() {
                let openAttr = (index < autoExpandLimit && record.prettyText.count <= autoExpandMaxChars) ? " open" : ""
                let invalidClass = record.kind.isInvalid ? " invalid" : ""
                body += "<details class=\"rec\(invalidClass)\"\(openAttr)>"
                body += "<summary>"
                body += "<span class=\"ln\">#\(record.lineNumber)</span>"
                body += "<span class=\"badge\(invalidClass)\">\(escapeHTML(record.kind.badgeText))</span>"
                for chip in record.summaryChips {
                    body += "<span class=\"chip\"><span class=\"ck\">\(escapeHTML(chip.key))</span>: \(escapeHTML(chip.value))</span>"
                }
                body += "</summary>"

                let displayText: String
                let wasClipped: Bool
                if record.prettyText.count > maxRecordDisplayChars {
                    displayText = String(record.prettyText.prefix(maxRecordDisplayChars))
                    wasClipped = true
                } else {
                    displayText = record.prettyText
                    wasClipped = false
                }

                if record.kind.isInvalid {
                    body += "<pre class=\"raw\">\(escapeHTML(displayText))</pre>"
                } else {
                    body += "<pre class=\"json\">\(highlightJSONHTML(displayText))</pre>"
                }
                if wasClipped {
                    body += "<div class=\"clipped\">… 单条记录过长，已折叠剩余内容（可切到“源码”查看完整行）</div>"
                }
                body += "</details>"
            }
        }

        if state.document.isTruncated {
            body += "<div class=\"more-hint\">已流式加载 \(state.document.formattedByteProgress)，点击顶部「加载更多」继续读取后续记录。</div>"
        }

        return """
            <!doctype html>
            <html>
            <head>
              <meta charset="utf-8">
              <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <style>
                :root {
                  color-scheme: light dark;
                  --rule: rgba(128, 128, 128, 0.24);
                  --card: rgba(128, 128, 128, 0.06);
                  --card-hover: rgba(128, 128, 128, 0.10);
                  --muted: rgba(128, 128, 128, 0.14);
                  --sub: #666;
                  --jk: #087b75;
                  --js: #a12637;
                  --jn: #225bb0;
                  --jb: #8747ae;
                  --jp: #6c737a;
                  --err: #c9342a;
                  --err-bg: rgba(201, 52, 42, 0.10);
                }
                @media (prefers-color-scheme: dark) {
                  :root {
                    --rule: rgba(255, 255, 255, 0.12);
                    --card: rgba(255, 255, 255, 0.04);
                    --card-hover: rgba(255, 255, 255, 0.07);
                    --muted: rgba(255, 255, 255, 0.09);
                    --sub: #9ea4ac;
                    --jk: #82d1c9;
                    --js: #f1a2a9;
                    --jn: #9fc4ff;
                    --jb: #d7a0eb;
                    --jp: #8b949e;
                    --err: #ff6961;
                    --err-bg: rgba(255, 105, 97, 0.12);
                  }
                }
                html, body { background: transparent; margin: 0; padding: 0; }
                body {
                  font: 13px/1.5 -apple-system, system-ui, sans-serif;
                  padding: 14px 18px 24px;
                }
                .banner {
                  font-size: 12px;
                  color: var(--sub);
                  margin-bottom: 10px;
                }
                .empty, .more-hint {
                  text-align: center;
                  color: var(--sub);
                  padding: 14px;
                  font-size: 12px;
                  border: 1px dashed var(--rule);
                  border-radius: 8px;
                  margin-top: 10px;
                }
                details.rec {
                  border: 1px solid var(--rule);
                  border-radius: 8px;
                  background: var(--card);
                  margin-bottom: 8px;
                  overflow: hidden;
                }
                details.rec.invalid {
                  border-color: var(--err);
                  background: var(--err-bg);
                }
                summary {
                  list-style: none;
                  cursor: pointer;
                  padding: 7px 10px;
                  display: flex;
                  flex-wrap: wrap;
                  align-items: center;
                  gap: 6px;
                  user-select: none;
                }
                summary::-webkit-details-marker { display: none; }
                summary::before {
                  content: "▸";
                  color: var(--sub);
                  font-size: 11px;
                  width: 10px;
                  display: inline-block;
                  transition: transform 0.12s ease;
                }
                details[open] > summary::before {
                  transform: rotate(90deg);
                }
                summary:hover { background: var(--card-hover); }
                .ln {
                  font: 11px/1.2 ui-monospace, monospace;
                  color: var(--sub);
                  min-width: 28px;
                }
                .badge {
                  font: 11px/1.2 ui-monospace, monospace;
                  padding: 2px 6px;
                  border-radius: 4px;
                  background: var(--muted);
                  color: var(--jk);
                }
                .badge.invalid {
                  background: var(--err-bg);
                  color: var(--err);
                  font-weight: 600;
                }
                .chip {
                  font-size: 11.5px;
                  padding: 1px 6px;
                  border-radius: 4px;
                  background: var(--muted);
                  max-width: 260px;
                  overflow: hidden;
                  text-overflow: ellipsis;
                  white-space: nowrap;
                }
                .ck { color: var(--sub); }
                pre.json, pre.raw {
                  margin: 0;
                  padding: 10px 12px;
                  border-top: 1px solid var(--rule);
                  font: 12.5px/1.5 ui-monospace, monospace;
                  overflow-x: auto;
                  white-space: pre;
                }
                .clipped {
                  font-size: 11.5px;
                  color: var(--sub);
                  padding: 6px 12px 10px;
                }
                .jk { color: var(--jk); }
                .js { color: var(--js); }
                .jn { color: var(--jn); }
                .jb { color: var(--jb); }
                .jp { color: var(--jp); }
              </style>
            </head>
            <body>\(body)</body>
            </html>
            """
    }

    /// Formats a loaded JSONL document into readable pretty-printed text (used by the QuickLook extension).
    static func formattedPlainText(for document: CodeDocument, maxRecords: Int = 200) -> String {
        let parsed = parseLines(document.text, startingLine: 1)
        var parts: [String] = []
        parts.reserveCapacity(min(parsed.records.count, maxRecords) + 1)

        for record in parsed.records.prefix(maxRecords) {
            let chipSummary = record.summaryChips.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            let header = chipSummary.isEmpty
                ? "// #\(record.lineNumber) \(record.kind.badgeText)"
                : "// #\(record.lineNumber) \(record.kind.badgeText) · \(chipSummary)"
            parts.append("\(header)\n\(record.prettyText)")
        }

        if document.isTruncated {
            parts.append("// — 已流式预览前 \(document.formattedByteProgress) —")
        }
        return parts.joined(separator: "\n\n")
    }

    /// Fast single-pass JSON syntax highlighter producing escaped HTML spans.
    static func highlightJSONHTML(_ json: String) -> String {
        let chars = Array(json)
        let count = chars.count
        var out = ""
        out.reserveCapacity(count + count / 3)
        var i = 0

        while i < count {
            let ch = chars[i]
            if ch == "\"" {
                let start = i
                i += 1
                while i < count {
                    let c = chars[i]
                    if c == "\\" {
                        i += 2
                        continue
                    }
                    if c == "\"" {
                        i += 1
                        break
                    }
                    i += 1
                }
                let token = String(chars[start..<min(i, count)])
                // Look ahead past whitespace for ':' to distinguish object key vs string value.
                var look = i
                while look < count && (chars[look] == " " || chars[look] == "\t") {
                    look += 1
                }
                let cls = (look < count && chars[look] == ":") ? "jk" : "js"
                out += "<span class=\"\(cls)\">\(escapeHTML(token))</span>"
            } else if ch == "-" || (ch >= "0" && ch <= "9") {
                let start = i
                i += 1
                while i < count {
                    let c = chars[i]
                    if (c >= "0" && c <= "9") || c == "." || c == "e" || c == "E" || c == "+" || c == "-" {
                        i += 1
                    } else {
                        break
                    }
                }
                out += "<span class=\"jn\">\(String(chars[start..<i]))</span>"
            } else if ch == "t" || ch == "f" || ch == "n" {
                let start = i
                while i < count && chars[i].isLetter {
                    i += 1
                }
                let word = String(chars[start..<i])
                if word == "true" || word == "false" || word == "null" {
                    out += "<span class=\"jb\">\(word)</span>"
                } else {
                    out += escapeHTML(word)
                }
            } else if ch == "{" || ch == "}" || ch == "[" || ch == "]" || ch == ":" || ch == "," {
                out += "<span class=\"jp\">\(ch)</span>"
                i += 1
            } else {
                out += escapeHTMLChar(ch)
                i += 1
            }
        }
        return out
    }

    private static func escapeHTML(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for ch in text {
            out += escapeHTMLChar(ch)
        }
        return out
    }

    private static func escapeHTMLChar(_ ch: Character) -> String {
        switch ch {
        case "&": return "&amp;"
        case "<": return "&lt;"
        case ">": return "&gt;"
        case "\"": return "&quot;"
        default: return String(ch)
        }
    }
}
