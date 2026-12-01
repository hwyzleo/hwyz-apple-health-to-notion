import Foundation

enum NotionIDParserError: LocalizedError {
    case invalidID

    var errorDescription: String? { "无法识别 Notion 页面链接或 ID" }
}

enum NotionIDParser {
    static func parse(_ input: String) throws -> String {
        let matches = input.matches(of: /[0-9a-fA-F]{32}|[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/)
        guard let match = matches.last else { throw NotionIDParserError.invalidID }
        let compact = String(match.output).replacingOccurrences(of: "-", with: "").lowercased()
        guard compact.count == 32 else { throw NotionIDParserError.invalidID }
        let index = compact.startIndex
        let p1 = compact[index..<compact.index(index, offsetBy: 8)]
        let p2Start = compact.index(index, offsetBy: 8)
        let p2 = compact[p2Start..<compact.index(p2Start, offsetBy: 4)]
        let p3Start = compact.index(index, offsetBy: 12)
        let p3 = compact[p3Start..<compact.index(p3Start, offsetBy: 4)]
        let p4Start = compact.index(index, offsetBy: 16)
        let p4 = compact[p4Start..<compact.index(p4Start, offsetBy: 4)]
        let p5 = compact[compact.index(index, offsetBy: 20)...]
        return "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
    }
}
