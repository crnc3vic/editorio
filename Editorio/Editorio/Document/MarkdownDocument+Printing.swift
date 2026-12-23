//
//  MarkdownDocument+Printing.swift
//  Editorio
//
//  The pages of a document, for File ▸ Print… and File ▸ Export as PDF….
//

import AppKit

extension MarkdownDocument {
    /// `printDocument(_:)` asks for this. The text is laid out in full here.
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        let view = makePrintView(for: info)
        view.layOutAll()
        return printOperation(of: view, info: info)
    }

    /// The rendered text on paper of the size in `info`, not laid out yet. A document without a render prints its text.
    func makePrintView(for info: NSPrintInfo) -> PrintableMarkdownView {
        syncContentFromSourceView()
        if ast == nil && !markdownContent.isEmpty && documentKind.isMarkdown { parseContentSync() }
        // Images were decoded off-main by `withInlineImagesReady` (AppDelegate+Print).
        let content = renderedContent.map { InlineImages.apply(to: $0, baseURL: imageBaseURL, decode: false).content }
            ?? NSAttributedString(string: markdownContent, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
        if info.topMargin == 0 && info.bottomMargin == 0 {
            info.topMargin = 72     // 1 inch
            info.bottomMargin = 72
            info.leftMargin = 72
            info.rightMargin = 72
        }
        return PrintableMarkdownView(attributedString: content, printInfo: info)
    }

    func printOperation(of view: PrintableMarkdownView, info: NSPrintInfo) -> NSPrintOperation {
        let operation = NSPrintOperation(view: view, printInfo: info)
        // The print view has no window, so without this the PDF panel and the
        // print queue name the job "Untitled" whatever tab is exported (#62).
        operation.jobTitle = (displayName as NSString).deletingPathExtension  // "beta", not "beta.md.pdf"
        return operation
    }
}
