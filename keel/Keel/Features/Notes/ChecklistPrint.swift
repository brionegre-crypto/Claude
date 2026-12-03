import UIKit
import SwiftUI

// MARK: - Print a checklist (or save it as a PDF) with real boxes to tick by hand
//
// From a checklist page, a routine, a task's steps or a task list: a clean US Letter page (A4 where that's the
// paper size), title and date at the top, a square box before each item, section headings kept, and as many pages
// as it needs. Opens iPhone's Print sheet (AirPrint), which can also save or share the PDF.

enum ChecklistPrint {
    struct Line { var text: String; var heading = false; var done = false; var indent = 0 }

    static func pdf(title: String, lines: [Line], subtitle: String? = nil) -> Data {
        let usesA4 = Locale.current.measurementSystem != .us
        let page = usesA4 ? CGRect(x: 0, y: 0, width: 595, height: 842) : CGRect(x: 0, y: 0, width: 612, height: 792)
        let margin: CGFloat = 54
        let width = page.width - margin * 2
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: {
            let f = UIGraphicsPDFRendererFormat()
            f.documentInfo = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Keel"]
            return f
        }())
        let titleFont = UIFont.systemFont(ofSize: 24, weight: .bold)
        let subFont = UIFont.systemFont(ofSize: 11, weight: .regular)
        let itemFont = UIFont.systemFont(ofSize: 14)
        let headFont = UIFont.systemFont(ofSize: 15, weight: .semibold)
        let ink = UIColor(white: 0.1, alpha: 1), soft = UIColor(white: 0.45, alpha: 1)
        let box: CGFloat = 14

        return renderer.pdfData { ctx in
            var y: CGFloat = 0
            func newPage(first: Bool) {
                ctx.beginPage()
                y = margin
                if first {
                    let t = NSAttributedString(string: title, attributes: [.font: titleFont, .foregroundColor: ink])
                    let h = t.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height
                    t.draw(with: CGRect(x: margin, y: y, width: width, height: h), options: .usesLineFragmentOrigin, context: nil)
                    y += h + 4
                    let sub = subtitle ?? Date().formatted(date: .complete, time: .omitted)
                    NSAttributedString(string: sub, attributes: [.font: subFont, .foregroundColor: soft]).draw(at: CGPoint(x: margin, y: y))
                    y += 26
                    let line = UIBezierPath(); line.move(to: CGPoint(x: margin, y: y - 8)); line.addLine(to: CGPoint(x: page.width - margin, y: y - 8))
                    soft.withAlphaComponent(0.4).setStroke(); line.lineWidth = 0.5; line.stroke()
                }
            }
            newPage(first: true)
            for l in lines {
                if l.heading {
                    let s = NSAttributedString(string: l.text, attributes: [.font: headFont, .foregroundColor: ink])
                    let h = s.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height
                    if y + h + 30 > page.height - margin { newPage(first: false) }
                    y += 8
                    s.draw(with: CGRect(x: margin, y: y, width: width, height: h), options: .usesLineFragmentOrigin, context: nil)
                    y += h + 8
                    continue
                }
                let indent = CGFloat(l.indent) * 22
                let textX = margin + indent + box + 12
                let textW = width - indent - box - 12
                let s = NSAttributedString(string: l.text, attributes: [.font: itemFont, .foregroundColor: l.done ? soft : ink,
                                                                        .strikethroughStyle: l.done ? NSUnderlineStyle.single.rawValue : 0])
                let h = max(box, s.boundingRect(with: CGSize(width: textW, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height)
                if y + h > page.height - margin { newPage(first: false) }
                let r = CGRect(x: margin + indent, y: y + 2, width: box, height: box)
                let p = UIBezierPath(roundedRect: r, cornerRadius: 2.5)
                ink.setStroke(); p.lineWidth = 1.2; p.stroke()
                if l.done {
                    let tick = UIBezierPath()
                    tick.move(to: CGPoint(x: r.minX + 3, y: r.midY)); tick.addLine(to: CGPoint(x: r.minX + 6, y: r.maxY - 3.5)); tick.addLine(to: CGPoint(x: r.maxX - 2.5, y: r.minY + 3))
                    tick.lineWidth = 1.6; tick.stroke()
                }
                s.draw(with: CGRect(x: textX, y: y, width: textW, height: h), options: .usesLineFragmentOrigin, context: nil)
                y += h + 14
            }
        }
    }

    @MainActor static func present(title: String, items: [String]) {
        present(title: title, lines: items.map { Line(text: $0) })
    }

    /// iPhone's Print sheet (print, or save/share the PDF from it).
    @MainActor static func present(title: String, lines: [Line], subtitle: String? = nil) {
        let data = pdf(title: title, lines: lines, subtitle: subtitle)
        let p = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.jobName = title
        info.outputType = .general
        p.printInfo = info
        p.printingItem = data
        p.present(animated: true)
    }

    /// The PDF as a file, for sharing.
    static func file(title: String, lines: [Line]) -> URL {
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "Checklist" : safe) + ".pdf")
        try? pdf(title: title, lines: lines).write(to: url)
        return url
    }

    /// A note's checklist: to-dos as boxes (ticked ones ticked), headings kept, other text as plain lines.
    @MainActor static func lines(for n: Note) -> [Line] {
        n.blocks.compactMap { b in
            let text = RichText.plain(b.text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            switch b.kind {
            case .todo: return Line(text: text, done: b.checked, indent: b.indent ?? 0)
            case .heading, .heading2, .heading3, .text: return Line(text: text, heading: true)       // a plain line reads as a label
            case .bullet, .numbered: return Line(text: text, indent: b.indent ?? 0)
            default: return nil
            }
        }
    }
}
