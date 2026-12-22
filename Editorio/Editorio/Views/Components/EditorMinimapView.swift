//
//  EditorMinimapView.swift
//  Editorio
//
//  The UNIFIED minimap for all documents (small and large files).
//  Placed in dedicated space at the right edge of the editor area.
//  Opaque background, pill-shaped line blocks showing document structure.
//  Replaces both the old MinimapView and any embedded overlays.
//

import Cocoa

/// Unified minimap view for all documents. Lives in a dedicated space
/// at the right side of the editor (not as a transparent overlay).
/// Shows a scaled-down representation of document content using
/// colored pill blocks. Supports drag-to-scroll.
final class EditorMinimapView: NSView {

    // MARK: - Constants

    /// Default width of the minimap panel.
    static let minimapWidth: CGFloat = 100

    /// Pathological content-size threshold above which `setContent`
    /// short-circuits the line-length scan and structural heading
    /// extraction. Files this large (multi-hundred-MB) cannot be
    /// meaningfully visualised in a 100 pt strip and the O(N) scans
    /// would freeze the main thread for tens of seconds.
    static let pathologicalSizeThreshold: Int = 50 * 1024 * 1024  // 50 MB

    // MARK: - Sublime-style character-cell rendering parameters

    /// Height of a single "character" cell in points. Matches Sublime
    /// Text's default `minimap_char_height: 2`. Combined with
    /// `cellInterline = 1` this yields a 3-pt line slot — large
    /// enough that lines remain visually distinct, small enough that
    /// a 500-line document fits in a typical 1500-pt window column.
    private let cellHeight: CGFloat = 2.0

    /// Width of a single character cell in points. Sublime defaults
    /// to 1; we use the same. Spaces and other whitespace are NOT
    /// drawn — the resulting negative space is the indentation
    /// visualisation that makes the minimap useful at a glance.
    private let cellWidth: CGFloat = 1.0

    /// Vertical gap between adjacent line cells. `cellHeight +
    /// cellInterline = 3 pt` is the per-line slot.
    private let cellInterline: CGFloat = 1.0

    /// Per-token opacity for body cells. Sublime's default text
    /// opacity is 0.6; the headers and code lines get a bump above
    /// this baseline (see `colourForLine(_:)`). A flat opacity
    /// across all cell colours produces flat, washed-out output —
    /// the per-class adjustment is what gives the new minimap its
    /// "shape".
    private let bodyOpacity: CGFloat = 0.55

    /// Headings are the "anchor points" of a long markdown document,
    /// so they render at full opacity in the heading colour to act
    /// as visual landmarks when scanning.
    private let headingOpacity: CGFloat = 0.95

    /// Code blocks render in the code-text colour at this opacity.
    /// Below body opacity so a wall of code reads as a textured
    /// region instead of overwhelming the body content above and
    /// below it.
    private let codeOpacity: CGFloat = 0.50

    /// Inline-emphasis boost: bold / italic / link text gets this
    /// much extra opacity over body cells, providing subtle
    /// in-paragraph contrast without dominating the strip.
    private let emphasisOpacity: CGFloat = 0.75

    /// Maximum number of character cells we render per line. Beyond
    /// this column we visually clip — Sublime does the same. Caps the
    /// per-line draw cost on the rare wrapped-source-line that runs
    /// to thousands of characters.
    private let maxCellsPerLine: Int = 200

    /// Maximum number of lines we are willing to draw at the
    /// fixed-height char-cell scale. Past this we hand off to the
    /// structural renderer (rhythm pillars). The threshold trades
    /// off "see every line at fixed scale" against bitmap memory
    /// (a 100×N pt bitmap at 2× retina is `100 × N × 4 × 4` bytes).
    /// 150 000 lines → ~240 MB which is the comfortable per-document
    /// ceiling on modern Macs; everything above falls through to the
    /// O(viewport) structural path.
    /// Tests lower this to exercise structural mode with small documents.
    var maxLinesForCharCellRender: Int = 150_000

    // MARK: - Layers

    /// Content layer showing the document overview.
    private let contentLayer = CALayer()

    /// Viewport indicator (slider showing visible area).
    private let sliderLayer = CALayer()

    // MARK: - State

    /// Total number of lines in the document.
    private var totalLineCount: Int = 0

    /// Line lengths (character count per line).
    private var lineLengths: [Int] = []

    /// Source text retained for structural-mode heading discovery.
    /// Tracked so a `bounds` change that flips into structural mode can
    /// rebuild the heading layer without re-asking the controller for
    /// the document text.
    private var contentText: String = ""

    /// The file over 50 MB this strip shows, and its lines once they are read.
    private var mappedFile: MemoryMappedTextFile?
    private var mapped: MappedMinimapContent?

    /// Scroll fraction (0.0 = top, 1.0 = bottom).
    private var scrollFraction: CGFloat = 0

    /// Viewport height as fraction of total document.
    private var viewportFraction: CGFloat = 0.1

    /// Whether the user is currently dragging.
    private var isDragging = false

    /// Content hash to avoid redundant re-renders.
    private var contentHash: Int = 0

    /// Cache key of the bitmap currently held by `contentLayer.contents`.
    /// Tracks `(contentHash, mode, integer-bounds-size, themeFingerprint)`
    /// — anything that changes the picture invalidates the cache. The
    /// integer-bounds part avoids needless re-renders for sub-pixel
    /// frame jiggle during live resize.
    private struct RenderCacheKey: Equatable {
        let contentHash: Int
        let mode: RenderMode
        let widthPt: Int
        let heightPt: Int
        let themeFingerprint: UInt64
        let band: Range<Int>
    }
    private var lastRenderedKey: RenderCacheKey?
    /// Byte offset of each line in `contentText` (granular band rendering).
    private var lineByteStarts: [Int] = []
    /// Lines held by the granular bitmap; the strip re-renders when the visible window leaves it.
    private var renderedBand: Range<Int> = 0..<0

    // MARK: - Public API

    /// Render mode picked by the most recent `renderContent()` pass.
    /// Granular = Sublime char cells at a fixed line slot (`MinimapGeometry`).
    /// Structural = density band + heading marks + section markers, for
    /// documents past `maxLinesForCharCellRender`.
    enum RenderMode: Equatable {
        case granular
        case structural
    }

    /// The mode used by the most recent `renderContent()` call. Exposed
    /// for tests to verify the LOD selection without pixel-diffing.
    private(set) var lastRenderMode: RenderMode = .granular

    /// Marks of the most recent structural render, for tests.
    private(set) var lastStructuralMarks: [StructuralMark] = []

    /// Most recent fractions pushed via `updateViewport(...)`. Exposed
    /// for the container's "push current viewport on tab activation"
    /// path — see `ContentContainerViewController.applyDocument(_:)`
    /// (defect 2).
    var currentScrollFraction: CGFloat { scrollFraction }
    var currentViewportFraction: CGFloat { viewportFraction }

    /// Callback when user drags the minimap to scroll.
    /// The fraction goes from 0.0 (top) to 1.0 (bottom).
    var onScroll: ((_ fraction: CGFloat) -> Void)?
    /// The source editor's real top line, when it is the scrolled pane (`MinimapEditorAnchor`).
    var editorViewport: (() -> MinimapEditorAnchor.Viewport?)?
    /// Scrolls the source editor to a UTF-16 offset: drag by line, not by estimated fraction.
    var onScrollToOffset: ((Int) -> Void)?
    /// Scrolls the source editor to a line of a memory-mapped file, loaded or not.
    var onScrollToFileLine: ((Int) -> Void)?
    /// True while the fractions come from the editor's real lines.
    private var followsLines = false
    private var realignPending = false

    /// Text color for pills (from theme).
    var pillColor: NSColor = .secondaryLabelColor {
        didSet { setNeedsRender() }
    }

    /// Background color (opaque — from theme).
    var minimapBackground: NSColor = NSColor(white: 0.12, alpha: 1.0) {
        didSet { layer?.backgroundColor = minimapBackground.cgColor }
    }

    /// Slider (viewport indicator) color.
    var sliderColor: NSColor = NSColor.white.withAlphaComponent(0.12) {
        didSet {
            sliderLayer.backgroundColor = sliderColor.cgColor
        }
    }

    /// Body text color used for structural mode heading marks. Set by
    /// `applyTheme(...)`; defaults to `pillColor`.
    private var structuralTextColor: NSColor = .secondaryLabelColor

    /// Per-line-class palette derived from the active theme (`EditorMinimapPalette.swift`).
    private var cellPalette: CellPalette = .makeDefault(textColor: .secondaryLabelColor)

    /// Per-line classification — the renderer maps each line to one of
    /// these and looks up the matching colour in `cellPalette`. Only
    /// resolved when the document is markdown; non-markdown documents
    /// render every line as `.body`.
    enum LineClass: UInt8 {
        case body
        case heading
        case code
        case list
        case quote
        case emphasis
        case link
    }
    private(set) var lineClasses: [LineClass] = []
    /// Line index → heading level, for the structural renderer.
    private var headingLevelByLine: [Int: Int] = [:]

    // MARK: - Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = minimapBackground.cgColor

        // Content layer.
        contentLayer.anchorPoint = CGPoint(x: 0, y: 0)
        contentLayer.masksToBounds = true
        layer?.addSublayer(contentLayer)

        // Slider layer — viewport indicator.
        sliderLayer.backgroundColor = sliderColor.cgColor
        sliderLayer.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        sliderLayer.borderWidth = 0.5
        sliderLayer.cornerRadius = 2.0
        layer?.addSublayer(sliderLayer)
    }

    override var isFlipped: Bool { true }
    /// A click in a background window scrolls at once, as on a scroller.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Content

    /// Set the document text content for minimap rendering.
    ///
    /// Hash-keyed: identical text is a no-op for the scan + render
    /// path, but `updateSlider()` is *always* called so the indicator
    /// reflects whatever scroll fractions were last pushed via
    /// `updateViewport(...)`. This makes a tab-swap that returns to
    /// a previously-rendered document cost ~zero.
    ///
    /// **Pathological-size guard (4th-regression hardening).** Content
    /// above `pathologicalSizeThreshold` (50 MB) skips the per-line
    /// scan and the heading-extraction `String.split` entirely — both
    /// are O(N) on the main thread and visibly freeze the UI on
    /// multi-hundred-MB files. The minimap renders an empty pane in
    /// that case (uniform background, slider only), which is the
    /// correct UX for a file too large to meaningfully visualise in a
    /// 100 pt strip anyway.
    func setContent(_ text: String) {
        // UTF-16 length first (O(1) for a bridged NSString; UTF-8 bytes ≥ UTF-16 units): a pathological
        // document is never transcoded or hashed.
        guard text.utf16.count <= Self.pathologicalSizeThreshold else { return clearContent() }
        (mappedFile, mapped) = (nil, nil)
        var native = text
        native.makeContiguousUTF8()  // a bridged NSString: one transcode, then fast hashing and scanning
        let hash = native.hashValue
        if hash == contentHash {
            // Same content as last time — keep the existing rendered
            // bitmap and just refresh the slider in case the caller is
            // about to push a new viewport. No scan, no render.
            updateSlider()
            return
        }
        guard native.utf8.count <= Self.pathologicalSizeThreshold else { return clearContent() }
        contentHash = hash
        contentText = native
        let scan = MinimapContentScan.scan(native)
        lineLengths = scan.lineLengths
        lineClasses = scan.lineClasses
        headingLevelByLine = scan.headingLevels
        totalLineCount = lineLengths.count
        var offset = 0
        lineByteStarts = lineLengths.map { length in defer { offset += length + 1 }; return offset }
        renderContent()
        updateSlider()
    }

    /// Shows a memory-mapped file: only the lines the strip shows are read from it.
    func setContent(of file: MemoryMappedTextFile) {
        guard mappedFile !== file else { return updateSlider() }
        clearContent()
        mappedFile = file
        MappedMinimapContent.load(file) { [weak self] content in
            guard let self, self.mappedFile === file else { return }
            self.mapped = content
            self.contentHash = ObjectIdentifier(file).hashValue
            self.totalLineCount = content.lines.count
            self.lastRenderMode = .granular
            // The fractions so far describe the loaded part of the file, not the file.
            if self.alignToEditorLines() == false {
                (self.scrollFraction, self.viewportFraction) = (0, 0)
                self.scheduleRealign()
            }
            self.renderContent()
            self.updateSlider()
        }
    }

    /// An empty pane (slider only): the previous document is forgotten.
    private func clearContent() {
        (mappedFile, mapped, renderedBand, lastRenderedKey) = (nil, nil, 0..<0, nil)
        contentHash = 0
        contentText = ""
        lineLengths = []
        lineByteStarts = []
        lineClasses = []
        headingLevelByLine = [:]
        totalLineCount = 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.contents = nil
        CATransaction.commit()
        updateSlider()
    }

    /// Update the viewport indicator position.
    func updateViewport(scrollFraction: CGFloat, viewportFraction: CGFloat) {
        let aligned = alignToEditorLines()
        if aligned == false { scheduleRealign() }
        // No exact top this tick: keep the last line-exact fractions, never the estimate.
        if aligned == nil || (aligned == false && !followsLines && mapped == nil) {
            self.scrollFraction = scrollFraction
            self.viewportFraction = viewportFraction
            followsLines = false
        }
        // During a drag the slider is pointer-locked to the cursor via
        // `applyDragPosition`. Letting the scroll-reported fraction
        // overwrite the slider position here causes accumulated drift
        // (the indicator lags behind). Guard against that by skipping
        // `updateSlider()` while a drag is in progress — only
        // `applyDragPosition` drives the slider during dragging.
        if !isDragging {
            updateSlider()
        }
    }

    /// Replaces the editor's estimated fractions with its real lines: lazy
    /// layout makes the editor's document height, and so its fraction, a guess.
    /// true: aligned; false: the editor has no exact top yet; nil: no source editor.
    private func alignToEditorLines() -> Bool? {
        guard lastRenderMode == .granular, totalLineCount > 1, let viewport = editorViewport?() else { return nil }
        guard let exact = MinimapEditorAnchor.fractions(for: viewport, in: contentText, lineStarts: lineByteStarts,
                                                        lineCount: totalLineCount) else { return false }
        (scrollFraction, viewportFraction) = (exact.scroll, exact.viewport)
        followsLines = true
        return true
    }

    /// Re-reads the editor's top once its layout settles (a few frames at most).
    private func scheduleRealign(attempt: Int = 0) {
        guard !realignPending || attempt > 0 else { return }
        realignPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            guard let self else { return }
            let aligned = self.alignToEditorLines()
            if aligned == false, attempt < 5 { return self.scheduleRealign(attempt: attempt + 1) }
            self.realignPending = false
            if aligned == true, !self.isDragging { self.updateSlider() }
        }
    }

    /// Apply theme colors.
    func applyTheme(background: NSColor, textColor: NSColor) {
        minimapBackground = background.blended(withFraction: 0.05, of: .black) ?? background
        pillColor = textColor.withAlphaComponent(0.6)
        sliderColor = textColor.withAlphaComponent(0.10)
        structuralTextColor = textColor
        cellPalette = CellPalette.make(from: ThemeManager.shared.currentTheme,
                                       fallbackTextColor: textColor)
        layer?.backgroundColor = minimapBackground.cgColor
        sliderLayer.backgroundColor = sliderColor.cgColor
        sliderLayer.borderColor = textColor.withAlphaComponent(0.18).cgColor
        // Force a re-render — the bitmap cache key includes the
        // palette fingerprint via `themeFingerprint`, so this is a
        // no-op when only `applyTheme` was called with the same
        // colours; on a real theme switch the cache miss triggers a
        // fresh char-cell pass.
        lastRenderedKey = nil
        setNeedsRender()
    }

    // MARK: - Rendering

    private var needsRenderFlag = false

    private func setNeedsRender() {
        guard !needsRenderFlag else { return }
        needsRenderFlag = true
        DispatchQueue.main.async { [weak self] in
            self?.needsRenderFlag = false
            self?.renderContent()
        }
    }

    /// Bitmap cache key fingerprint of the active theme — when only
    /// the theme changes (background/text colour) the bitmap must
    /// re-render but the document hash hasn't moved, so we mix the
    /// theme colours into the cache key so a theme switch invalidates.
    private var themeFingerprint: UInt64 {
        let bg = (minimapBackground.cgColor.components ?? []).reduce(into: UInt64(1469598103934665603)) { acc, c in
            acc &*= 1099511628211
            acc &+= UInt64(bitPattern: Int64((c * 1024).rounded()))
        }
        let fg = (structuralTextColor.cgColor.components ?? []).reduce(into: bg) { acc, c in
            acc &*= 1099511628211
            acc &+= UInt64(bitPattern: Int64((c * 1024).rounded()))
        }
        return fg
    }

    /// LOD selection.
    ///
    /// Granular = Sublime-style char-cell rendering at a fixed
    /// vertical scale (`cellHeight + cellInterline`); the content
    /// layer is taller than the view for long documents and scrolls
    /// in lock-step with the editor.
    ///
    /// Structural = "rhythm pillars" — O(viewport) heading + density
    /// rendering. Used for files past `maxLinesForCharCellRender`
    /// where the fixed-scale bitmap would exceed reasonable memory
    /// limits (a 100×N pt @2× bitmap for 30 K+ lines crosses 100 MB).
    /// We do NOT have hysteresis here — the threshold is large enough
    /// (20 K lines) that flipping back and forth via small edits is
    /// vanishingly unlikely.
    private func selectMode() -> RenderMode {
        guard totalLineCount > 0 else { return lastRenderMode }
        return mapped == nil && totalLineCount > maxLinesForCharCellRender ? .structural : .granular
    }

    private func renderContent() {
        guard bounds.width > 0, bounds.height > 0, totalLineCount > 0 else { return }

        let mode = selectMode()
        lastRenderMode = mode
        let geo = geometry(for: mode)
        let band = mode == .structural ? 0..<0 : (geo.covers(renderedBand) ? renderedBand : geo.band())

        let key = RenderCacheKey(
            contentHash: contentHash,
            mode: mode,
            widthPt: Int(bounds.width.rounded()),
            heightPt: Int(bounds.height.rounded()),
            themeFingerprint: themeFingerprint,
            band: band
        )
        if key == lastRenderedKey { return }
        lastRenderedKey = key

        switch mode {
        case .granular:
            renderGranular(band: band, geometry: geo)
        case .structural:
            renderedBand = 0..<0
            renderStructural()
        }
    }

    /// Sublime-style geometry for the current state. Structural mode (and an
    /// empty strip) squeezes the whole document into the strip height.
    private func geometry(for mode: RenderMode? = nil) -> MinimapGeometry {
        let lines = max(1, totalLineCount)
        let squeezed = (mode ?? lastRenderMode) == .structural || totalLineCount == 0
        return MinimapGeometry(lineCount: lines,
                               slot: squeezed ? max(1, bounds.height) / CGFloat(lines) : cellHeight + cellInterline,
                               viewHeight: bounds.height,
                               scrollFraction: scrollFraction,
                               viewportFraction: viewportFraction)
    }

    /// **Granular path — Sublime Text-style character cells**
    /// (`MinimapCellRenderer`). Lines draw at a fixed slot, so a long document
    /// stays readable; only `band` (about three strips of lines around the
    /// visible window) is in the bitmap. `updateSlider()` scrolls the strip
    /// with the editor and asks for a new band when the window leaves it.
    private func renderGranular(band: Range<Int>, geometry geo: MinimapGeometry) {
        let leftMargin: CGFloat = 4.0
        let layout = MinimapCellRenderer.Layout(
            width: bounds.width, slot: geo.slot, cellHeight: cellHeight, cellWidth: cellWidth,
            leftMargin: leftMargin,
            maxColumns: min(maxCellsPerLine, Int(max(2, bounds.width - 2 * leftMargin) / cellWidth)),
            scale: 2)
        let starts = lineByteStarts
        let image = mapped.map { $0.image(band: band, layout: layout, color: cellPalette.color(for:)) }
            ?? contentText.utf8.withContiguousStorageIfAvailable { bytes in
            MinimapCellRenderer.render(bytes: bytes, lineStarts: starts, band: band, layout: layout) { line in
                self.cellPalette.color(for: line < self.lineClasses.count ? self.lineClasses[line] : .body)
            }
        } ?? nil
        guard let cgImage = image else { return }
        renderedBand = band
        lastStructuralMarks = []  // no marks in granular mode

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.frame = CGRect(x: 0, y: geo.bandOffset(band), width: bounds.width,
                                    height: CGFloat(band.count) * geo.slot)
        contentLayer.contents = cgImage
        contentLayer.contentsScale = 2.0
        contentLayer.magnificationFilter = .nearest
        contentLayer.minificationFilter = .nearest
        CATransaction.commit()
    }

    /// Resolves the active palette colour for a line classification.
    /// Each call is a single dictionary-free switch — the bitmap pass
    /// does this 10 K+ times per dense file, so the cost matters.
    ///
    /// Structural path — Concept C: Rhythm Pillars.
    ///
    /// Divides the minimap height into `cellCount` equal cells.
    /// Each cell is rendered as a rounded-rect "pillar" whose width
    /// and opacity encode text density. Heading cells override the
    /// body style with a bright full-width (or proportionally wide)
    /// bar plus a left-edge accent circle.
    ///
    /// Design properties:
    ///   - Zero empty gaps: every cell renders at minimum width/opacity.
    ///   - Same rounded-rect visual language as the granular mode pills.
    ///   - All colours derive from `structuralTextColor` → works in
    ///     any theme automatically.
    ///   - O(cellCount) rendering — ~80 cells for a 480pt minimap,
    ///     independent of document length.
    private func renderStructural() {
        let width = bounds.width
        let height = bounds.height
        let size = NSSize(width: width, height: max(1, height))

        // Phase 1 (heading levels) ran once in `setContent` (`MinimapContentScan`).

        // ─── Phase 2: compute max line length once ───────────────────
        var maxLen: Int = 1
        for len in lineLengths { if len > maxLen { maxLen = len } }

        // ─── Phase 3: layout constants ───────────────────────────────
        let cellCount = max(20, Int(height / 6))
        let cellHeight = height / CGFloat(cellCount)
        let cellGap: CGFloat = 1.0
        let leftMargin: CGFloat = 5.0
        let rightMargin: CGFloat = 5.0
        let usableWidth = width - leftMargin - rightMargin
        let minPillarWidth = usableWidth * 0.15
        let maxPillarWidth = usableWidth * 0.88
        let cornerRadius = min(1.5, cellHeight * 0.4)

        // ─── Phase 4: bitmap render ──────────────────────────────────
        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }

        let ctx = NSGraphicsContext(bitmapImageRep: bitmapRep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let cgCtx = ctx.cgContext
        cgCtx.scaleBy(x: 2, y: 2)
        cgCtx.clear(CGRect(origin: .zero, size: size))

        var marks: [StructuralMark] = []

        for i in 0..<cellCount {
            let cellTopY = CGFloat(i) * cellHeight
            let pillarY = cellTopY + cellGap * 0.5
            let pillarH = cellHeight - cellGap

            // Map cell to line range.
            let lineStart = Int(Double(i) / Double(cellCount) * Double(totalLineCount))
            let lineEnd   = min(totalLineCount, Int(Double(i + 1) / Double(cellCount) * Double(totalLineCount)))

            // Find the highest-priority heading in this cell's range.
            var cellHeadingLevel = 0
            var cellHeadingLine = lineStart
            for li in lineStart..<lineEnd {
                if let lvl = headingLevelByLine[li], (cellHeadingLevel == 0 || lvl < cellHeadingLevel) {
                    cellHeadingLevel = lvl
                    cellHeadingLine  = li
                }
            }

            // Compute text density for body cells.
            var density: CGFloat = 0
            if lineEnd > lineStart {
                var sum = 0
                for li in lineStart..<lineEnd { sum += lineLengths[li] }
                let mean = Double(sum) / Double(lineEnd - lineStart)
                density = CGFloat(min(1.0, mean / Double(maxLen)))
            }

            let pillarRect: CGRect
            let fillColor: CGColor

            if cellHeadingLevel == 0 {
                // Body cell: width/opacity encode density.
                let w = minPillarWidth + (maxPillarWidth - minPillarWidth) * density
                let alpha = 0.09 + 0.17 * density   // lerp(0.09, 0.26, density)
                pillarRect = CGRect(x: leftMargin, y: pillarY, width: max(minPillarWidth, w), height: pillarH)
                fillColor  = structuralTextColor.withAlphaComponent(alpha).cgColor
                cgCtx.setFillColor(fillColor)
                cgCtx.addPath(CGPath(roundedRect: pillarRect,
                                     cornerWidth: cornerRadius,
                                     cornerHeight: cornerRadius,
                                     transform: nil))
                cgCtx.fillPath()
            } else {
                // Heading cell: subtle tonal step above body cells.
                // Alphas are ~1.5-2x typical body (0.09-0.26), compressed
                // hierarchy so headings are recognizable but not dominant.
                let (barWidth, barAlpha): (CGFloat, CGFloat)
                switch cellHeadingLevel {
                case 1:  (barWidth, barAlpha) = (usableWidth * 0.90, 0.32)
                case 2:  (barWidth, barAlpha) = (usableWidth * 0.75, 0.28)
                default: (barWidth, barAlpha) = (usableWidth * 0.60, 0.24)
                }
                let clampedW = max(minPillarWidth, barWidth)
                pillarRect = CGRect(x: leftMargin, y: pillarY, width: clampedW, height: pillarH)
                fillColor  = structuralTextColor.withAlphaComponent(barAlpha).cgColor

                cgCtx.setFillColor(fillColor)
                cgCtx.addPath(CGPath(roundedRect: pillarRect,
                                     cornerWidth: cornerRadius,
                                     cornerHeight: cornerRadius,
                                     transform: nil))
                cgCtx.fillPath()

                // Left-edge accent dot (2px diameter, same alpha as bar).
                let accentR: CGFloat = 1.0
                let accentCX = leftMargin - accentR - 1.0
                let accentCY = pillarY + pillarH * 0.5
                let accentRect = CGRect(x: accentCX - accentR, y: accentCY - accentR,
                                        width: accentR * 2, height: accentR * 2)
                cgCtx.setFillColor(fillColor)
                cgCtx.fillEllipse(in: accentRect)

                let y = cellTopY
                marks.append(StructuralMark(
                    kind: .heading(level: cellHeadingLevel),
                    line: cellHeadingLine,
                    y: y
                ))
            }
        }

        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = bitmapRep.cgImage else { return }

        // ─── Phase 5: section markers (data only, no visual) ─────────
        // Emit .section marks at the start of every run of ≥3 consecutive
        // blank lines so the `lastStructuralMarks` public seam preserves
        // its documented contract for callers (e.g. tests) that navigate
        // section breaks. The Rhythm Pillars visual already represents
        // density variation, so no visible dot is drawn — only the mark
        // is appended.
        marks += StructuralMark.sections(lineLengths: lineLengths, height: height)

        lastStructuralMarks = marks

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentLayer.frame = CGRect(origin: .zero, size: size)
        contentLayer.contents = cgImage
        contentLayer.contentsScale = 2.0
        CATransaction.commit()
    }

    private func updateSlider() {
        guard bounds.height > 0 else { return }
        var geo = geometry()
        if lastRenderMode == .granular, totalLineCount > 0, !geo.covers(renderedBand) {
            renderContent()  // the visible window left the rendered band
            geo = geometry()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sliderLayer.frame = CGRect(x: 0, y: geo.sliderY, width: bounds.width, height: geo.sliderHeight)
        contentLayer.frame.origin.y = lastRenderMode == .granular ? geo.bandOffset(renderedBand) : 0
        CATransaction.commit()
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        renderContent()
        updateSlider()
    }

    // MARK: - Mouse Interaction

    /// Whether scrolling is possible (document fits in viewport = no scroll). Not
    /// before a mapped file's lines are known: a fraction would mean the loaded part.
    var isScrollable: Bool { viewportFraction < 0.99 && (mappedFile == nil || mapped != nil) }

    /// Where within the slider the user initially clicked, measured from the
    /// slider's top edge in view coordinates. Preserved across the entire drag
    /// gesture so the slider tracks 1:1 with the cursor without jumping.
    private var dragGrabOffset: CGFloat = 0

    override func mouseDown(with event: NSEvent) {
        guard isScrollable else { return }
        let location = convert(event.locationInWindow, from: nil)
        let sliderFrame = currentSliderFrame()
        if sliderFrame.contains(location) {
            // Grab inside the slider: lock offset from cursor to slider top.
            dragGrabOffset = location.y - sliderFrame.minY
        } else {
            // Track click outside slider: centre slider under cursor.
            dragGrabOffset = currentSliderHeight() / 2
        }
        isDragging = true
        applyDragPosition(cursorY: location.y)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, isScrollable else { return }
        let location = convert(event.locationInWindow, from: nil)
        applyDragPosition(cursorY: location.y)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        // Reconcile the slider to the scroll view's final reported position.
        // During the drag, `updateViewport` skipped `updateSlider()` to
        // prevent drift; now that the drag is over, snap the indicator to
        // wherever the document actually scrolled to.
        updateSlider()
    }

    /// Converts a cursor Y position into a scroll fraction and pushes it.
    ///
    /// Core invariant: `slider.minY == cursorY - dragGrabOffset`, clamped
    /// so the slider stays inside [0, maxSliderY].  Converting that clamped
    /// slider-top position to a fraction gives perfectly 1:1 tracking with
    /// no jump on click and correct clamping at both ends.
    private func applyDragPosition(cursorY: CGFloat) {
        guard let newFraction = geometry().scrollFraction(forSliderTop: cursorY - dragGrabOffset) else { return }
        scrollFraction = newFraction
        updateSlider()
        let visible = Int((viewportFraction * CGFloat(totalLineCount)).rounded())
        let line = Int((newFraction * CGFloat(max(0, totalLineCount - visible))).rounded())
        if mapped != nil, editorViewport?() != nil {
            onScrollToFileLine?(newFraction >= 1 ? totalLineCount - 1 : line)
        } else if followsLines, let scrollTo = onScrollToOffset,
           let offset = MinimapEditorAnchor.utf16Offset(ofLine: line, in: contentText, lineStarts: lineByteStarts) {
            scrollTo(offset)
        } else {
            onScroll?(newFraction)
        }
    }

    /// Height of the viewport indicator in view coordinates.
    private func currentSliderHeight() -> CGFloat { geometry().sliderHeight }

    /// Frame of the viewport indicator in view coordinates.
    private func currentSliderFrame() -> CGRect {
        let geo = geometry()
        return CGRect(x: 0, y: geo.sliderY, width: bounds.width, height: geo.sliderHeight)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}
