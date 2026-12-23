//
//  PDFExport.swift
//  Editorio
//
//  File ▸ Export as PDF…: asks for the file first, then lays out the pages in
//  short steps, so the window keeps answering. AppKit's `saveToPDF(_:)` lays
//  out all of the text before its panel comes, and it does not start in the
//  folder of the document.
//

import Cocoa
import UniformTypeIdentifiers

final class PDFExport: NSObject {
    private static let papers: [(name: String, size: NSSize)] = [
        ("A3", NSSize(width: 842, height: 1191)), ("A4", NSSize(width: 595, height: 842)), ("A5", NSSize(width: 420, height: 595)),
        ("US Letter", NSSize(width: 612, height: 792)), ("US Legal", NSSize(width: 612, height: 1008)),
    ]

    private let document: MarkdownDocument
    private let window: NSWindow
    private let paper = NSPopUpButton()
    private let orientation = NSPopUpButton()
    private var done: ((Bool) -> Void)?

    init(_ document: MarkdownDocument, in window: NSWindow) {
        self.document = document
        self.window = window
    }

    func ask() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.directoryURL = document.fileURL?.deletingLastPathComponent()
        panel.nameFieldStringValue = HTMLExport.name(of: document) + ".pdf"
        panel.accessoryView = paperView()
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            let info = printInfo(for: url)
            status("Exporting “\(url.lastPathComponent)”…")
            document.withInlineImagesReady { [self] _ in
                write(info) { [self] isWritten in
                    status(isWritten ? "Exported “\(url.lastPathComponent)”." : "“\(url.lastPathComponent)” could not be exported.")
                }
            }
        }
    }

    private func status(_ message: String) {
        (window.windowController as? DocumentWindowController)?.contentContainer?.statusBar?.showFlashMessage(message, duration: 4)
    }

    private func paperView() -> NSView {
        paper.addItems(withTitles: Self.papers.map(\.name))
        orientation.addItems(withTitles: ["Portrait", "Landscape"])
        let size = document.printInfo.paperSize
        let isWide = document.printInfo.orientation == .landscape
        let (width, height) = (min(size.width, size.height), max(size.width, size.height))
        paper.selectItem(at: Self.papers.firstIndex { abs($0.size.width - width) < 3 && abs($0.size.height - height) < 3 } ?? 1)
        orientation.selectItem(at: isWide ? 1 : 0)
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Paper Size:"), paper], [NSTextField(labelWithString: "Orientation:"), orientation]])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        paper.setAccessibilityLabel("Paper Size")
        orientation.setAccessibilityLabel("Orientation")
        let view = NSStackView(views: [grid])
        view.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        view.frame.size = view.fittingSize
        return view
    }

    private func printInfo(for url: URL) -> NSPrintInfo {
        let info = document.printInfo.copy() as! NSPrintInfo
        let isWide = orientation.indexOfSelectedItem == 1
        let size = Self.papers[max(0, paper.indexOfSelectedItem)].size
        info.paperSize = isWide ? NSSize(width: size.height, height: size.width) : size
        info.orientation = isWide ? .landscape : .portrait
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        return info
    }

    /// The pages of the document as the PDF that `info` names.
    func write(_ info: NSPrintInfo, done: @escaping (Bool) -> Void) {
        self.done = done
        layOut(document.makePrintView(for: info), info)
    }

    private func layOut(_ view: PrintableMarkdownView, _ info: NSPrintInfo) {
        guard view.layOutMore(5_000) else {
            return DispatchQueue.main.async { [self] in layOut(view, info) }
        }
        let operation = document.printOperation(of: view, info: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = view.frame.height > 50_000
        operation.canSpawnSeparateThread = true
        operation.runModal(for: window, delegate: self, didRun: #selector(didRun(_:success:contextInfo:)),
                           contextInfo: Unmanaged.passRetained(self).toOpaque())  // nobody else keeps the delegate
    }

    @objc private func didRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        done?(success)
        done = nil
        contextInfo.map { Unmanaged<PDFExport>.fromOpaque($0).release() }
    }
}
