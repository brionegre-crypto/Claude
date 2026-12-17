import Foundation

/// Reads a Word document (.docx) on this iPhone: its paragraphs with their heading and list styles, and its title.
/// A .docx is a zip of XML; the words live in word/document.xml, the title in docProps/core.xml.
enum WordDoc {
    enum Style { case title, heading1, heading2, heading3, list, plain }
    struct Paragraph { var style: Style; var text: String }

    static func read(_ data: Data) -> (title: String?, paragraphs: [Paragraph])? {
        guard ZipReader.isZip(data) else { return nil }
        let entries = ZipReader.entries(data)
        guard let doc = entries.first(where: { $0.path == "word/document.xml" }),
              let xml = ZipReader.extract(doc, from: data) else { return nil }
        let reader = Reader()
        let parser = XMLParser(data: xml)
        parser.delegate = reader
        _ = parser.parse()
        guard !reader.paragraphs.isEmpty else { return nil }

        var title: String?
        if let core = entries.first(where: { $0.path == "docProps/core.xml" }),
           let d = ZipReader.extract(core, from: data) {
            let meta = TitleReader()
            let p = XMLParser(data: d)
            p.delegate = meta
            _ = p.parse()
            let t = meta.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { title = t }
        }
        if title == nil, let t = reader.paragraphs.first(where: { $0.style == .title && !$0.text.isEmpty }) { title = t.text }
        return (title, reader.paragraphs)
    }

    /// The words, a paragraph a line, for the transcript reader.
    static func text(_ paragraphs: [Paragraph]) -> String {
        paragraphs.map(\.text).joined(separator: "\n")
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var paragraphs: [Paragraph] = []
        private var text = ""
        private var style: Style = .plain
        private var inText = false
        private var depth = 0          // paragraphs inside text boxes sit inside another paragraph

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "w:p":
                depth += 1
                if depth == 1 { text = ""; style = .plain }
            case "w:t": inText = true
            case "w:tab": text += "\t"
            case "w:br", "w:cr": text += "\n"
            case "w:pStyle":
                guard depth == 1 else { break }
                let v = (attributes["w:val"] ?? "").lowercased()
                if v == "title" { style = .title }
                else if v.hasPrefix("heading") || v.hasPrefix("berschrift") || v.hasPrefix("titre") {
                    switch v.last?.wholeNumberValue ?? 1 {
                    case 1: style = .heading1
                    case 2: style = .heading2
                    default: style = .heading3
                    }
                } else if v.contains("list") { style = .list }
            case "w:numPr":
                if depth == 1, style == .plain { style = .list }
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "w:t": inText = false
            case "w:p":
                depth -= 1
                if depth == 0 {
                    paragraphs.append(.init(style: style, text: text.trimmingCharacters(in: .whitespaces)))
                } else {
                    text += "\n"
                }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText { text += string }
        }
    }

    private final class TitleReader: NSObject, XMLParserDelegate {
        var title = ""
        private var inTitle = false
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "dc:title" { inTitle = true }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "dc:title" { inTitle = false }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inTitle { title += string }
        }
    }
}
