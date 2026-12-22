//
//  PreviewViewController+Links.swift
//  Editorio
//
//  What a click on a link in the preview does.
//

import Cocoa

/// Where a link in a document leads. Pure, so every kind of link can be tested without a click.
enum PreviewLink: Equatable {
    /// A web page or a mail address. `isDisguised`: the text names another site than the one it opens.
    case web(URL, isDisguised: Bool)
    /// A heading of this document.
    case heading(String)
    /// A file, with a heading in it when the link names one.
    case file(URL, heading: String?)
    /// A kind of link that is never opened from a document.
    case blocked

    private static let webSchemes: Set<String> = ["http", "https", "mailto"]

    init(target: String, text: String, document: URL?) {
        let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if target.hasPrefix("#") {
            self = .heading(String(target.dropFirst()))
            return
        }
        let scheme = Self.scheme(of: target)
        if let scheme, scheme != "file" {
            guard Self.webSchemes.contains(scheme),
                  let url = URL(string: target) ?? target.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init) else {
                self = .blocked
                return
            }
            self = .web(url, isDisguised: scheme != "mailto" && Self.isDisguised(text: text, host: url.host))
            return
        }
        if target.hasPrefix("//") || target.isEmpty {
            self = .blocked
            return
        }
        var path = target
        var heading: String?
        if let hash = path.firstIndex(of: "#") {
            heading = String(path[path.index(after: hash)...])
            path = String(path[..<hash])
        }
        if let question = path.firstIndex(of: "?") { path = String(path[..<question]) }
        if scheme == "file" {
            guard let url = URL(string: path), url.isFileURL, url.host ?? "" == "" || url.host == "localhost" else {
                self = .blocked
                return
            }
            self = .file(url.standardizedFileURL, heading: heading)
            return
        }
        path = path.removingPercentEncoding ?? path
        if path.hasPrefix("/") {
            self = .file(URL(fileURLWithPath: path).standardizedFileURL, heading: heading)
        } else if let folder = document?.deletingLastPathComponent() {
            self = .file(folder.appendingPathComponent(path).standardizedFileURL, heading: heading)
        } else {
            self = .blocked
        }
    }

    /// `https` of `https://a.b`. Nil for `notes: 1.md` and `C.md`, which are file names.
    private static func scheme(of target: String) -> String? {
        guard let colon = target.firstIndex(of: ":") else { return nil }
        let scheme = target[..<colon].lowercased()
        guard scheme.count > 1, scheme.first?.isLetter == true,
              scheme.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || "0123456789+-.".unicodeScalars.contains($0)) }),
              target[target.index(after: colon)...].first != " " else { return nil }
        return scheme
    }

    /// `[https://bank.com](https://other.com)`: the text looks like an address, of another site.
    private static func isDisguised(text: String, host: String?) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.contains(where: \.isWhitespace), text.contains(".") else { return false }
        let address = text.contains("://") ? text : "https://" + text
        guard let shown = URLComponents(string: address)?.host, let ending = shown.split(separator: ".").last,
              shown.contains("."), ending.count >= 2, ending.allSatisfy(\.isLetter) else { return false }
        func site(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
        // `README.md` and `main.swift` are file names, not sites.
        if !text.contains("://"), !text.hasPrefix("www."), FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/" + shown)) { return false }
        return site(shown) != site(host?.lowercased() ?? "")
    }
}

extension PreviewViewController {
    /// Other files are opened by their own app. A script or an app is never opened by a click.
    private static let openedByOtherApps: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "tiff", "bmp", "mp3", "m4a", "wav", "mp4", "mov", "csv",
        "docx", "xlsx", "pptx", "pages", "numbers", "key", "rtf",
    ]

    private var windowController: DocumentWindowController? { view.window?.windowController as? DocumentWindowController }

    func openLink(_ target: String, text: String) {
        PerfLogger.action("link_click", ["url": target])
        if let guide = GuideDocument(link: target) { return GuideDocument.open(guide) }
        switch PreviewLink(target: target, text: text, document: windowController?.activeMarkdownDocument?.fileURL) {
        case .web(let url, let isDisguised): openWebPage(url, asking: isDisguised, text: text)
        case .heading(let anchor):
            if !scrollToHeading(anchor) { tell("This document has no heading “\(anchor.removingPercentEncoding ?? anchor)”.") }
        case .file(let url, let heading): openFile(url, heading: heading)
        case .blocked: tell("Editorio does not open this kind of link: \(target.prefix(80))")
        }
    }

    private func tell(_ message: String) {
        windowController?.contentContainer?.statusBar?.showFlashMessage(message, duration: 4)
    }

    private func openWebPage(_ url: URL, asking: Bool, text: String) {
        guard !AppEnvironment.isRunningTests, !AppEnvironment.isRunningPerfHarness else { return }
        guard asking else {
            NSWorkspace.shared.open(url)
            return
        }
        let alert = NSAlert()
        alert.messageText = "This link opens another site"
        alert.informativeText = "The text says \(text.trimmingCharacters(in: .whitespacesAndNewlines)), but the link opens:\n\(url.absoluteString)"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Open")
        // AppKit gives a Cancel button the Escape key only, and Return would open the link.
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = ""
        alert.window.initialFirstResponder = alert.buttons[0]
        if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(url) }
    }

    /// What can be done with a path. The sandbox refuses a file whose folder the person never opened.
    private enum Reach { case file, folder, missing, refused }

    private static func reach(_ url: URL) -> Reach {
        let file = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return errno == EPERM || errno == EACCES ? .refused : .missing }
        defer { close(file) }
        var info = stat()
        return fstat(file, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR ? .folder : .file
    }

    private func openFile(_ link: URL, heading: String?, mayAsk: Bool = true) {
        var url = link
        var reach = Self.reach(url)
        if reach == .missing, url.pathExtension.isEmpty {
            let page = url.appendingPathExtension("md")  // `[Setup](setup)`, as wikis write it
            if Self.reach(page) == .file { (url, reach) = (page, .file) }
        }
        let real = url.resolvingSymlinksInPath()
        switch reach {
        case .missing:
            tell("“\(url.lastPathComponent)” was not found in “\(url.deletingLastPathComponent().lastPathComponent)”.")
        case .refused:
            guard mayAsk, let window = view.window, !AppEnvironment.isRunningTests else {
                return tell("“\(url.lastPathComponent)” cannot be read.")
            }
            let document = windowController?.activeMarkdownDocument
            var folder = url.deletingLastPathComponent().path
            if let own = document?.fileURL?.deletingLastPathComponent().path, folder.hasPrefix(own + "/") { folder = own }
            ImageFolderAccessBar.requestAccess(
                to: folder, from: window, visible: document,
                message: "To open the files that this document links to, choose the folder “\((folder as NSString).lastPathComponent)” and click Allow."
            ) { [weak self] granted in if granted { self?.openFile(link, heading: heading, mayAsk: false) } }
        case .folder:
            guard !AppEnvironment.isRunningTests, !NSWorkspace.shared.isFilePackage(atPath: real.path) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([real])
        case .file where FileTypeDescriptor.isEditableFile(at: real):
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
                if let error, !AppEnvironment.isRunningTests { NSApp.presentError(error) }
                if let heading, let document = document as? MarkdownDocument { Self.show(heading, in: document, tries: 40) }
            }
        case .file where Self.openedByOtherApps.contains(real.pathExtension.lowercased()):
            if !AppEnvironment.isRunningTests { NSWorkspace.shared.open(real) }
        case .file:
            tell("“\(url.lastPathComponent)” is not opened from a link. Open it in Finder.")
        }
    }

    /// The other document is parsed and shown a moment after it opens: looks for the heading until then.
    private static func show(_ heading: String, in document: MarkdownDocument, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let controller = document.hostController, controller.activeMarkdownDocument === document,
                  let preview = controller.contentContainer?.previewViewController else { return }
            if document.renderedContent != nil, preview.scrollToHeading(heading) { return }
            if tries > 0 { show(heading, in: document, tries: tries - 1) }
        }
    }

    // MARK: Headings

    /// The view that shows the preview now.
    var visibleTextView: NSTextView { largePreviewTextView ?? textView }

    /// Every heading in the preview with its place, HTML headings included.
    var headings: [OutlineEntry] {
        guard let text = visibleTextView.textStorage else { return [] }
        var result: [OutlineEntry] = []
        text.enumerateAttribute(.editorioHeading, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let title = value as? String else { return }
            let level = text.attribute(.editorioHeadingLevel, at: range.location, effectiveRange: nil) as? Int ?? 1
            result.append(OutlineEntry(title: title, level: level, location: range.location))
        }
        return result
    }

    /// False when no heading has that name.
    @discardableResult
    func scrollToHeading(_ anchor: String) -> Bool {
        if anchor.isEmpty || anchor.lowercased() == "top" {
            scrollToCharacter(0)
            return true
        }
        let headings = self.headings
        guard let index = HeadingSlug.index(of: anchor, in: headings.map(\.title)) else { return false }
        scrollToCharacter(headings[index].location)
        return true
    }

    /// Puts the line of a character at the top.
    func scrollToCharacter(_ location: Int) {
        guard let pane = SplitPane.preview(of: self) else { return }
        SplitAnchorScroll.scroll(pane.scrollView, documentView: pane.documentView, toOffset: location)
    }
}
