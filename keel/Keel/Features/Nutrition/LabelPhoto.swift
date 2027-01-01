import SwiftUI
import Vision

// MARK: - A still photo of the pack
//
// Live camera text comes as loose scraps in any order. A sharp still, read at full accuracy and put back into the
// label's own rows, keeps every number next to its name.

enum LabelPhoto {
    struct Piece: Sendable { var text: String; var x: CGFloat; var y: CGFloat; var height: CGFloat; var angle: CGFloat }
    struct Page: Sendable { var rows = ""; var prose = "" }          // the panel, row by row · the text as it flows, for the ingredients

    /// Pieces (y down) back into rows, straightening a label that was held at an angle.
    static func rows(_ pieces: [Piece]) -> String {
        guard !pieces.isEmpty else { return "" }
        let turn = -pieces.map(\.angle).sorted()[pieces.count / 2]
        let level = pieces.map { p -> Piece in
            var q = p
            q.x = p.x * cos(turn) - p.y * sin(turn)
            q.y = p.x * sin(turn) + p.y * cos(turn)
            return q
        }.sorted { $0.y < $1.y }
        var rows: [[Piece]] = []
        for p in level {
            // The same row when the middles sit within half of the smaller text's height of each other.
            if let last = rows.last, let near = last.min(by: { abs($0.y - p.y) < abs($1.y - p.y) }), abs(near.y - p.y) < 0.5 * min(max(near.height, 1), max(p.height, 1)) {
                rows[rows.count - 1].append(p)
            } else { rows.append([p]) }
        }
        return rows.map { $0.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") }.joined(separator: "\n")
    }

    /// Everything printed in the photo, turned the right way up if it was taken sideways.
    @MainActor static func text(in image: UIImage) async -> Page {
        guard let cg = MealVision.resized(image, maxSide: 3000).cgImage else { return Page() }
        return await Task.detached(priority: .userInitiated) {
            var best = Page(), score = -1
            for way in [CGImagePropertyOrientation.up, .right, .left] {
                let page = recognize(cg, way)
                let n = LabelParser.parse(page.rows, prose: page.prose).quality * 1000 + min(999, page.rows.count)
                if n > score { best = page; score = n }
                if score >= 6000 || (way == .up && page.rows.count > 400) { break }
            }
            return best
        }.value
    }

    private static func recognize(_ cg: CGImage, _ way: CGImagePropertyOrientation) -> Page {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = false                       // it "corrects" numbers and ingredient names
        req.recognitionLanguages = ["en-US"]
        try? VNImageRequestHandler(cgImage: cg, orientation: way).perform([req])
        let turned = way == .right || way == .left
        let w = CGFloat(turned ? cg.height : cg.width), h = CGFloat(turned ? cg.width : cg.height)
        var pieces: [Piece] = []
        for o in req.results ?? [] {
            guard let t = o.topCandidates(1).first?.string else { continue }
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: (1 - p.y) * h) }
            let tl = at(o.topLeft), tr = at(o.topRight), bl = at(o.bottomLeft), br = at(o.bottomRight)
            pieces.append(Piece(text: t, x: (tl.x + br.x) / 2, y: (tl.y + br.y) / 2, height: hypot(bl.x - tl.x, bl.y - tl.y), angle: atan2(tr.y - tl.y, tr.x - tl.x)))
        }
        return Page(rows: rows(pieces), prose: pieces.map(\.text).joined(separator: "\n"))
    }

    /// Barcodes in a photo, best first, only ones that really are a product's.
    @MainActor static func barcode(in image: UIImage) async -> ProductCode.Read? {
        guard let cg = MealVision.resized(image, maxSide: 3000).cgImage else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let req = VNDetectBarcodesRequest()
            try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([req])
            let reads = (req.results ?? []).sorted { $0.confidence > $1.confidence }
                .compactMap { o in o.payloadStringValue.map { ProductCode.read($0, upce: o.symbology == .upce) } }
            return reads.first { if case .product = $0 { return true }; return false } ?? reads.first
        }.value
    }
}
