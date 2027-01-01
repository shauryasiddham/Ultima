import AppKit
import PDFKit
import UltimaCore
import SystemKit

/// Reading, changing and writing documents. Every change keeps a copy of the original first
/// (Application Support/Ultima/Backups, newest 40), so "undo that" always works.
enum Documents {
    struct Content {
        var text = ""
        /// Pages or a picture, when there are no words to read.
        var pictures: [Data] = []
    }

    static let limit = 150_000
    static let pictureTypes: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "tiff", "webp", "bmp"]

    /// Call on a background queue.
    static func read(_ url: URL) throws -> Content {
        let ext = url.pathExtension.lowercased(), name = url.lastPathComponent
        var c = Content()
        switch ext {
        case "pdf":
            guard let doc = PDFDocument(url: url) else { throw FileWork.Oops(say: "I couldn't open \(name).") }
            guard !doc.isLocked else { throw FileWork.Oops(say: "\(name) is locked with a password.") }
            c.text = doc.string ?? ""
            // A scan has no text, so look at its pages instead.
            if c.text.trimmingCharacters(in: .whitespacesAndNewlines).count < 40 {
                for i in 0..<min(6, doc.pageCount) {
                    if let p = doc.page(at: i), let j = jpeg(p.thumbnail(of: CGSize(width: 1200, height: 1600), for: .mediaBox)) { c.pictures.append(j) }
                }
            }
        case "docx": c.text = WordText.paragraphs(try part(url, "word/document.xml")).joined(separator: "\n")
        case "pptx":
            for i in 1...200 {
                guard let x = try? part(url, "ppt/slides/slide\(i).xml") else { break }
                c.text += "Slide \(i):\n" + SheetText.words(x).joined(separator: "\n") + "\n"
            }
        case "xlsx":
            let shared = (try? part(url, "xl/sharedStrings.xml")) ?? ""
            for i in 1...8 { if let x = try? part(url, "xl/worksheets/sheet\(i).xml") { c.text += "Sheet \(i):\n" + SheetText.csv(x, shared: shared) + "\n" } }
        case "rtf", "rtfd", "doc", "odt":
            guard let s = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) else { throw FileWork.Oops(say: "I couldn't read \(name).") }
            c.text = s.string
        case let e where pictureTypes.contains(e):
            guard let i = NSImage(contentsOf: url), let j = jpeg(i) else { throw FileWork.Oops(say: "I couldn't open that picture.") }
            c.pictures = [j]
        default: c.text = try plain(url).text
        }
        if c.text.count > limit { c.text = String(c.text.prefix(limit)) + "\n(The rest is too long to read.)" }
        if c.text.isEmpty, c.pictures.isEmpty { throw FileWork.Oops(say: "\(name) is empty, or it isn't something I can read.") }
        return c
    }

    private static func plain(_ url: URL) throws -> (text: String, encoding: String.Encoding) {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size < 5_000_000 else { throw FileWork.Oops(say: "\(url.lastPathComponent) is too big for me to read.") }
        let d = try Data(contentsOf: url)
        guard !d.prefix(4000).contains(0) else { throw FileWork.Oops(say: "I can't read that kind of file yet.") }
        if let s = String(data: d, encoding: .utf8) { return (s, .utf8) }
        if let s = String(data: d, encoding: .windowsCP1252) { return (s, .windowsCP1252) }
        throw FileWork.Oops(say: "I can't read that kind of file yet.")
    }

    /// One file from inside a Word, PowerPoint or Excel document (they're zip files).
    private static func part(_ url: URL, _ inside: String) throws -> String {
        guard let s = Shell.output("/usr/bin/unzip", ["-p", url.path, inside]), !s.isEmpty else { throw FileWork.Oops(say: "I couldn't read \(url.lastPathComponent).") }
        return s
    }

    static func jpeg(_ i: NSImage) -> Data? {
        guard let cg = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let k = min(1, 1500 / CGFloat(max(cg.width, cg.height))), w = Int(CGFloat(cg.width) * k), h = Int(CGFloat(cg.height) * k)
        guard w > 0, h > 0, let x = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        x.setFillColor(.white)
        x.fill(CGRect(x: 0, y: 0, width: w, height: h))
        x.interpolationQuality = .high
        x.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return x.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.75]) }
    }

    // MARK: Changing

    static func canEdit(_ url: URL) -> Bool {
        !["pdf", "pptx", "xlsx", "doc", "odt", "rtfd", "pages", "numbers", "key"].contains(url.pathExtension.lowercased()) && !pictureTypes.contains(url.pathExtension.lowercased())
    }

    /// Works out the new version without saving it. `missed` are changes whose text wasn't found.
    static func change(_ url: URL, _ edits: [TextEdit]) throws -> (save: () throws -> Void, before: String, after: String, missed: [TextEdit]) {
        switch url.pathExtension.lowercased() {
        case "docx":
            let xml = try part(url, "word/document.xml")
            let r = WordText.apply(edits, to: xml)
            return ({
                let fm = FileManager.default
                let tmp = fm.temporaryDirectory.appendingPathComponent("ultima-\(UUID().uuidString)")
                try fm.createDirectory(at: tmp.appendingPathComponent("word"), withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: tmp) }
                try r.xml.write(to: tmp.appendingPathComponent("word/document.xml"), atomically: true, encoding: .utf8)
                let copy = tmp.appendingPathComponent("new.docx")
                try fm.copyItem(at: url, to: copy)
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
                p.arguments = ["-q", "-X", copy.path, "word/document.xml"]
                p.currentDirectoryURL = tmp
                try p.run()
                p.waitUntilExit()
                guard p.terminationStatus == 0, (try? part(copy, "word/document.xml")) == r.xml else { throw FileWork.Oops(say: "I couldn't save \(url.lastPathComponent), so I left it as it was.") }
                try Data(contentsOf: copy).write(to: url)
            }, WordText.paragraphs(xml).joined(separator: "\n"), WordText.paragraphs(r.xml).joined(separator: "\n"), r.missed)
        case "rtf":
            guard let old = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) else { throw FileWork.Oops(say: "I couldn't read \(url.lastPathComponent).") }
            let s = NSMutableAttributedString(attributedString: old)
            var missed: [TextEdit] = []
            for e in edits {
                if e.find.isEmpty {
                    s.append(NSAttributedString(string: "\n" + e.replace, attributes: s.length > 0 ? s.attributes(at: s.length - 1, effectiveRange: nil) : [:]))
                    continue
                }
                var from = 0, hit = false
                while from <= s.length {
                    let r = (s.string as NSString).range(of: e.find, options: [], range: NSRange(location: from, length: s.length - from))
                    guard r.location != NSNotFound else { break }
                    s.replaceCharacters(in: r, with: e.replace)
                    from = r.location + (e.replace as NSString).length
                    hit = true
                    if !e.all { break }
                }
                if !hit { missed.append(e) }
            }
            return ({
                let d = try s.data(from: NSRange(location: 0, length: s.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
                try d.write(to: url)
            }, old.string, s.string, missed)
        default:
            let old = try plain(url)
            let r = TextEdit.apply(edits, to: old.text)
            return ({
                guard let d = r.text.data(using: old.encoding) ?? r.text.data(using: .utf8) else { throw FileWork.Oops(say: "I couldn't save that.") }
                try d.write(to: url)
            }, old.text, r.text, r.missed)
        }
    }

    /// Copies the original somewhere safe and returns where.
    static func backUp(_ url: URL) throws -> URL {
        let fm = FileManager.default
        let dir = AppPaths.file("Backups")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        let to = dir.appendingPathComponent(f.string(from: Date()) + " " + url.lastPathComponent)
        try fm.copyItem(at: url, to: to)
        let old = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted().dropLast(40)
        for o in old { try? fm.removeItem(at: dir.appendingPathComponent(o)) }
        return to
    }

    // MARK: Writing

    static let kinds = ["word": "docx", "pdf": "pdf", "text": "txt", "markdown": "md", "csv": "csv", "webpage": "html"]

    /// A name nobody's using yet: "Essay", "Essay 2"…
    static func free(_ dir: URL, _ name: String, _ ext: String) -> URL {
        var url = dir.appendingPathComponent(name + "." + ext), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(name) \(n).\(ext)"); n += 1 }
        return url
    }

    /// The finished file's contents. Word and PDF come as simple HTML from Claude. Call on the main thread.
    static func make(_ content: String, kind: String) -> Data? {
        guard kind == "word" || kind == "pdf" else { return content.data(using: .utf8) }
        // Pictures and styles would be fetched from the web, so only the words and headings stay.
        let safe = content.replacingOccurrences(of: "(?is)<(script|style|iframe|object)\\b.*?</\\1>|<(img|link|meta|base)\\b[^>]*>", with: "", options: .regularExpression)
        let html = """
        <html><head><meta charset="utf-8"><style>body{font:12pt Helvetica Neue,Helvetica;line-height:1.4;color:#000}h1{font-size:22pt}h2{font-size:16pt}h3{font-size:13pt}\
        table{border-collapse:collapse}td,th{border:1px solid #999;padding:4pt 7pt;text-align:left}</style></head><body>\(safe)</body></html>
        """
        guard let d = html.data(using: .utf8), let s = try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil), s.length > 0 else { return nil }
        if kind == "word" { return try? s.data(from: NSRange(location: 0, length: s.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]) }
        // Printed to a file, so it's split into real pages.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ultima-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let info = NSPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = tmp
        (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (64, 64, 64, 64)
        info.isVerticallyCentered = false
        info.isHorizontallyCentered = false
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: info.paperSize.width - 128, height: info.paperSize.height - 128))
        view.appearance = NSAppearance(named: .aqua)
        view.textStorage?.setAttributedString(s)
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        return op.run() ? try? Data(contentsOf: tmp) : nil
    }
}
