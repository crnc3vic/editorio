//
//  StableScrollGeometry.swift
//  Editorio
//
//  Owns the stable scroll geometry of the TextKit 2 large-file editor.
//
//  1. Height. The text view's frame height comes from `StableHeightModel`
//     (built off the main thread) instead of TextKit 2's estimate, which
//     swings by several hundred per cent while scrolling (`LargeFileMinimapScrollTests`
//     T7: 362 % on a 600-section document). Once TextKit has laid out the
//     document's end, the frame ends exactly there.
//  2. Placement. Text is shown where TextKit 2 lays it out; nothing is moved
//     against TextKit's own coordinates (NSTextView re-derives its viewport
//     from the clip on every pass, so a relocated viewport does not stick).
//     A jump to a character relocates TextKit onto that character and puts
//     the clip on its line.
//  3. Fractions. The scroller's knob, the minimap and fraction jumps read and
//     write the reader's position in the MODEL's space (the character at the
//     clip top, through the model): stable however TextKit's estimate moves.
//
//  Main-thread cost per layout pass: a fragment lookup and, at the end of
//  the document, one segment query. The O(n) model build runs on a
//  background queue.
//

import AppKit

@MainActor
final class StableScrollGeometry {
    weak var textView: EditorTextView?
    weak var scrollView: NSScrollView?

    private(set) var model: StableHeightModel?
    /// Height of one visual row, measured from laid-out fragments.
    private(set) var rowHeight: CGFloat = 0
    private var buildGeneration: UInt64 = 0
    private var pendingRebuild: DispatchWorkItem?
    /// A build requested before the container had a width (content set before
    /// the first layout); it runs on the first layout pass that has one.
    private var buildWaitsForWidth = false
    /// A finished model waits here while the reader is scrolling: swapping
    /// the frame height mid-gesture costs one long layout pass (a hitch).
    private var pendingModel: StableHeightModel?
    private var pendingSince: CFTimeInterval = 0
    private var lastScroll: CFTimeInterval = 0
    private var lastNotedClipY: CGFloat = 0
    private static let idleBeforeSwap: CFTimeInterval = 0.15
    /// A rebuilt model (zoom, resize) installs at the latest after this long,
    /// scrolling or not: waiting for idle alone starved it while the reader
    /// kept scrolling (6.1 report: the bar "ended" at 75–80 %).
    private static let maxPendingInstall: CFTimeInterval = 0.5
    /// Where TextKit ends the document minus where the model does, learned
    /// whenever the document's end is laid out.
    var endCorrection: CGFloat = 0
    /// A placement still to be refined once TextKit has laid the character
    /// out (its line then goes exactly to the clip top).
    var pendingTarget: (offset: Int, passesLeft: Int, hidden: CGFloat)?
    /// The reader asked for the end (⌘↓, End, knob at the bottom): the clip
    /// follows the end while TextKit settles it.
    var wantsEnd = false
    /// Start of the line that was at the clip top when the pane's width began
    /// to change: it stays there once the text is re-wrapped.
    var widthAnchor: Int?
    /// When the width last changed: clip moves soon after are TextKit's
    /// re-layout, not the reader scrolling.
    var widthChangedAt: CFTimeInterval = 0
    /// The text at the clip top after the last pass, as the model's y, the clip then, and how much
    /// further the wheel pointed; and how far a wheel moved the clip since (nil: not at all). See +Continuity.
    var readerPlace: (modelY: CGFloat, clipY: CGFloat, owed: CGFloat)?
    var wheelStep: CGFloat?
    var wheelTurns: UInt64 = 0  // a delayed step of a jump sees that the reader went on
    /// The first line did not come to the clip at 0: no new try until the reader scrolls. See +Continuity.
    var gaveUpAtTop = false
    /// The model does not describe the text or its wrap: a new one is on its way.
    var isRebuilding = false
    /// The clip's latest move, by whatever moved it.
    var lastMove: CGFloat = 0
    /// Set while this object moves the clip itself.
    var isPlacing = false
    /// Snapshot source for rebuilds after edits (the editor's mirror).
    var textSnapshot: () -> NSString = { "" }
    /// Called after the frame took a new modelled height.
    var onHeightChange: (() -> Void)?
    /// Test hook: one line per placement decision.
    static var trace: ((String) -> Void)?

    init(textView: EditorTextView, scrollView: NSScrollView) {
        self.textView = textView
        self.scrollView = scrollView
        textView.stableHeight = { [weak self] in self?.documentHeight }
        textView.onWidthChange = { [weak self] in self?.scheduleRebuild(after: 0.15) }
        textView.addViewportLayoutObserver { [weak self] in self?.viewportDidLayout() }
        textView.stableGeometry = self
        let scroller = PlacingScroller()  // the knob places exactly, like the minimap
        scroller.onKnobTrack = { [weak self] fraction in self?.scroll(toFraction: fraction) ?? false }
        scroller.fractionProvider = { [weak self] in self?.readingFraction }
        scrollView.verticalScroller = scroller
        // Every pane that has a geometry (source and preview) reports its own
        // scrolls: a pending end request must end when the reader moves away.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                               object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteScroll() }
        }
        NotificationCenter.default.addObserver(forName: NSScrollView.didLiveScrollNotification,
                                               object: scrollView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteWheel() }
        }
    }

    // MARK: - Model space

    var modelHeight: CGFloat? {
        guard let model, rowHeight > 0 else { return nil }
        return CGFloat(model.totalRows) * rowHeight
    }

    /// The text container's inset (top = bottom), in view points. The model,
    /// `endCorrection` and TextKit's frames are in layout coordinates; the
    /// frame height, clip and the y values this type hands out are in view
    /// coordinates, which add this inset.
    var insetY: CGFloat { textView?.textContainerOrigin.y ?? 0 }

    /// Document height (the frame's), or nil until the model and row height exist.
    var documentHeight: CGFloat? { modelHeight.map { $0 + endCorrection + 2 * insetY } }

    /// Model height plus both insets: the frame height before any end correction.
    var paddedModelHeight: CGFloat? { modelHeight.map { $0 + 2 * insetY } }

    /// Start of the line the model places at `y`, or nil without a model.
    func offset(atY y: CGFloat) -> Int? {
        guard let model, rowHeight > 0 else { return nil }
        return model.offset(atRow: max(0, Int((y - insetY) / rowHeight)))
    }

    /// Modelled y of the line holding `offset`.
    func y(forOffset offset: Int) -> CGFloat? {
        guard let model, rowHeight > 0 else { return nil }
        return CGFloat(model.rowsBefore(offset: offset)) * rowHeight + insetY
    }

    // MARK: - Building

    /// New content: rebuild now from `text` (no main-thread copy).
    func contentDidReset(_ text: String) {
        model = nil
        rowHeight = 0  // re-measured on the next layout: a render can change the fonts
        endCorrection = 0
        rebuild(from: text as NSString)
    }

    /// The text was edited: rebuild once typing pauses.
    func contentDidEdit() {
        invalidateBuilds()
        scheduleRebuild(after: 0.3)
    }

    private func invalidateBuilds() {
        buildGeneration &+= 1
        pendingModel = nil
        isRebuilding = true
    }

    /// Font changed: row height and columns must be measured again.
    func fontDidChange() {
        rowHeight = 0
        endCorrection = 0
        scheduleRebuild(after: 0)
    }

    private func scheduleRebuild(after delay: TimeInterval) {
        isRebuilding = true
        pendingRebuild?.cancel()
        let work = DispatchWorkItem { [weak self] in  // copy: the mirror keeps mutating
            guard let self else { return }
            self.pendingRebuild = nil
            self.rebuild(from: self.textSnapshot().copy() as? NSString ?? "")
        }
        pendingRebuild = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func rebuild(from text: NSString) {
        invalidateBuilds()
        guard let columns = currentColumns() else { buildWaitsForWidth = true; return }
        buildWaitsForWidth = false
        let generation = buildGeneration
        DispatchQueue.global(qos: .userInitiated).async {
            let built = StableHeightModel.build(text, columns: columns)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.buildGeneration == generation else { return }
                if self.pendingModel == nil { self.pendingSince = CACurrentMediaTime() }
                self.pendingModel = built
                self.installWhenIdle()
            }
        }
    }

    /// The clip view moved (wheel, drag, jump).
    func noteScroll() {
        // Bounds notifications also come from width changes and re-sizes; only
        // a vertical move is the reader scrolling (and defers a model install).
        guard let y = scrollView?.contentView.bounds.minY, abs(y - lastNotedClipY) >= 0.5 else { return }
        lastMove = isPlacing ? 0 : y - lastNotedClipY
        lastNotedClipY = y
        lastScroll = CACurrentMediaTime()
        guard !isPlacing else {
            readerPlace = nil  // put there on purpose: the next pass reads the new place
            return
        }
        // AppKit moves the clip too when it lays out the text around a new place.
        if textView?.isLayingOut == true, pendingTarget != nil { return }
        pendingTarget = nil  // the reader moved on
        wantsEnd = false
        if now() - widthChangedAt > 0.5 { widthAnchor = nil }
    }

    private func installWhenIdle() {
        guard let built = pendingModel else { return }
        let now = CACurrentMediaTime()
        let idle = now - lastScroll, waited = now - pendingSince
        guard idle >= Self.idleBeforeSwap || waited >= Self.maxPendingInstall else {
            let wait = min(Self.idleBeforeSwap - idle, Self.maxPendingInstall - waited)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.01, wait)) { [weak self] in
                self?.installWhenIdle()
            }
            return
        }
        pendingModel = nil
        // An edit's rebuild keeps the wrap: TextKit's end sits where it did
        // relative to the model, so the correction stays (the frame must not
        // drop under the reader). A new wrap re-learns it at the end.
        let rewrapped = built.columns != model?.columns
        if rewrapped { endCorrection = 0 }
        model = built
        isRebuilding = pendingRebuild != nil  // a build that a later change has already made old
        readerPlace = nil  // the old model's y: the next pass reads it in this one
        applyModelHeight()
        restoreWidthAnchor(final: true)  // same wrap: nothing moves, the anchor ends
        textView?.needsLayout = true  // the end, if laid out, corrects the new height
    }

    /// Columns per row at the current container width (monospaced font).
    private func currentColumns() -> Int? {
        guard let textView, let container = textView.textContainer, let font = textView.font else { return nil }
        let usable = container.size.width - 2 * container.lineFragmentPadding
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        guard usable > 0, advance > 0 else { return nil }
        return max(1, Int((usable / advance).rounded(.down)))
    }

    /// Re-run the text view's sizing so the stable height takes effect.
    func applyHeight() {
        guard let textView, let height = documentHeight else { return }
        if abs(textView.frame.height - height) >= 0.5 {
            Self.trace?("height \(Int(textView.frame.height)) → \(Int(height)) correction \(Int(endCorrection))")
        }
        withPlacing { textView.setFrameSize(textView.frame.size) }  // a clamp of the clip is not a scroll
        onHeightChange?()
    }

    /// `applyHeight` for a new model. Until it came, TextKit laid the text out at its own estimates, and
    /// the reader can be below the modelled end: the frame grows there instead of moving them up. Not at
    /// the frame bottom, where a wider pane needs the shorter frame.
    private func applyModelHeight() {
        guard let textView, let clip = scrollView?.contentView else { return }
        let y = clip.bounds.minY, isAtEnd = clip.bounds.maxY >= textView.frame.height - 0.5
        applyHeight()
        guard !isAtEnd, y - clip.bounds.minY >= 0.5,
              widthAnchor == nil, pendingTarget == nil, !wantsEnd else { return }  // these place the text themselves
        setClip(y)
    }

    /// Grow the frame so `bottom` fits (TextKit lays text out past the model).
    func ensureRoom(for bottom: CGFloat) {
        guard let modelHeight = paddedModelHeight, let height = documentHeight, bottom > height + 0.5 else { return }
        endCorrection = bottom - modelHeight
        applyHeight()
    }

    // MARK: - After each viewport layout

    /// Re-check after text was re-laid outside a viewport pass (syntax
    /// colours applied late invalidate and re-lay the visible paragraphs).
    func revalidate() {
        DispatchQueue.main.async { [weak self] in self?.viewportDidLayout() }
    }

    private func viewportDidLayout() {
        guard let textView, let scrollView else { return }
        let layoutManager = textView.textKit2LayoutManager
        guard let content = layoutManager.textContentManager else { return }
        guard let viewport = layoutManager.textViewportLayoutController.viewportRange else {
            // Below the last line: an empty page.
            if let pending = pendingTarget {
                forgetPlace()
                return place(pending.offset, passesLeft: pending.passesLeft, hidden: pending.hidden)
            }
            _ = keptPlace(clip: scrollView.contentView.bounds, hasText: false)
            return
        }
        if rowHeight == 0 { measureRowHeight(layoutManager, viewport) }
        if buildWaitsForWidth, currentColumns() != nil { scheduleRebuild(after: 0) }
        guard let modelHeight = paddedModelHeight, let height = documentHeight else { return }
        let document = content.documentRange
        let clip = scrollView.contentView.bounds
        Self.trace?("layout clip \(Int(clip.minY)) frame \(Int(textView.frame.height)) pending \(pendingTarget?.offset ?? -1) end \(wantsEnd)")

        if let pending = pendingTarget {
            forgetPlace()
            place(pending.offset, passesLeft: pending.passesLeft, hidden: pending.hidden)
            return
        }
        // Just after a width change TextKit re-lays the text at the old clip
        // (where a narrower wrap's end can now be): hold the anchored line
        // instead of reading the end there.
        if let anchor = widthAnchor, now() - widthChangedAt < 0.5 {
            forgetPlace()
            place(anchor, passesLeft: 3)
            return
        }
        if keptPlace(clip: clip, hasText: true) { return }
        // The document's end is laid out, or the reader is at the bottom with
        // the end close below the laid-out text (TextKit placed it past the
        // modelled frame): the frame ends exactly there, and a reader at (or
        // asking for) the bottom stays at it.
        // Within a second of a width change that kept a line at the top, the
        // clip at the frame bottom is that placement (the frame not yet grown
        // to TextKit's re-wrap), not a reader at the end.
        let atBottom = wantsEnd || (clip.maxY >= height - 0.5 && now() - widthChangedAt >= 1)
        let remaining = content.offset(from: viewport.endLocation, to: document.endLocation)
        if remaining > 0, !wantsEnd { return growAhead(clip: clip) }
        guard remaining == 0 || atBottom, let layoutEnd = Self.endY(layoutManager, document) else { return }
        let end = layoutEnd + 2 * insetY  // view bottom: the text's end plus both insets
        Self.trace?("endcheck remaining \(remaining) end \(Int(end)) frame \(Int(height)) atBottom \(atBottom)")
        // At the bottom with the end still below the laid-out text, TextKit's
        // end is an estimate; within a few screens it is adjacent text and
        // close, and each pass refines it until the end itself is laid out.
        guard remaining == 0 || end - clip.maxY <= 20 * clip.height else {
            // Far below: TextKit placed the text above the end past the modelled
            // frame (a fast scroll laid it out at its estimates). The frame grows
            // to that estimate so the reader can go on; the end itself, once
            // laid out, sets the exact height.
            if end > height + 0.5 {
                endCorrection = end - modelHeight
                applyHeight()
            }
            if wantsEnd { showEndAgain() }  // asked for the end: go on to it
            return
        }
        if abs(end - height) >= 0.5 {
            Self.trace?("end \(Int(end)) frame \(Int(height)) atBottom \(atBottom)")
            endCorrection = end - modelHeight
            applyHeight()
        }
        if atBottom || scrollView.contentView.bounds.maxY > textView.frame.height + 0.5 { pinToEnd() }
    }

    /// The model's y of the text at the clip top, the way into its paragraph included. It reads the
    /// laid-out viewport: a question for a point can make TextKit estimate again.
    func modelYAtTop(of clip: NSRect) -> CGFloat? {
        guard let textView, let model else { return nil }
        let layoutTop = max(0, clip.minY - insetY)
        let textLayout = textView.textKit2LayoutManager
        guard let content = textLayout.textContentManager,
              let viewport = textLayout.textViewportLayoutController.viewportRange else { return nil }
        var top: CGFloat?
        textLayout.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            guard frame.maxY > layoutTop else {
                return fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
            }
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            let end = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.endLocation)
            // A picture is one row in the model, however high it is.
            let below = end >= model.length ? model.totalRows : model.rowsBefore(offset: end)
            let rows = max(1, below - model.rowsBefore(offset: start))
            let into = max(0, min(layoutTop - frame.minY, CGFloat(rows) * rowHeight))
            top = y(forOffset: start).map { $0 + into }
            return false
        }
        return top
    }

    /// The smallest per-row height among laid-out fragments — plain rows;
    /// a fallback-font (emoji) row is taller and must not set the scale.
    private func measureRowHeight(_ layoutManager: NSTextLayoutManager, _ viewport: NSTextRange) {
        var best = CGFloat.greatestFiniteMagnitude
        layoutManager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            let lines = fragment.textLineFragments.count
            if lines > 0, fragment.layoutFragmentFrame.height > 0 {
                best = min(best, fragment.layoutFragmentFrame.height / CGFloat(lines))
            }
            return fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
        }
        if best < .greatestFiniteMagnitude {
            rowHeight = best
            applyModelHeight()
        }
    }

    /// Bottom of the document's last line (TextKit's extra line fragment included).
    static func endY(_ layoutManager: NSTextLayoutManager, _ document: NSTextRange) -> CGFloat? {
        var maxY: CGFloat?
        layoutManager.enumerateTextSegments(in: NSTextRange(location: document.endLocation),
                                            type: .standard, options: []) { _, rect, _, _ in
            maxY = max(maxY ?? 0, rect.maxY)
            return true
        }
        if let maxY { return maxY }
        // No segment at the very end (no extra line fragment): the last fragment's bottom.
        let last = layoutManager.textLayoutFragment(for: document.endLocation)
            ?? layoutManager.textContentManager?.location(document.endLocation, offsetBy: -1)
                .flatMap { layoutManager.textLayoutFragment(for: $0) }
        return last.map { $0.layoutFragmentFrame.maxY }
    }
}
