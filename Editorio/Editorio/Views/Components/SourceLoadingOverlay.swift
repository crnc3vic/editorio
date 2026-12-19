//
//  SourceLoadingOverlay.swift
//  Editorio
//
//  Created on 2026-08-25.
//
//  The centred "Loading…" overlay shown over the editor panes during a
//  multi-MB tab activation.
//
//  Extracted from `ContentContainerViewController.installSourceLoadingOverlay`
//  on 2026-08-25. It is a self-contained view region — one container, one
//  spinner, one label, and thirteen constraints, with no dependency on any
//  container state beyond the view it centres in — which is the first
//  extraction seam CONTRIBUTING.md, "File size limits" names. The container is over the Never cap
//  and this change adds anchor wiring to it, so the ratchet requires the
//  lines back.
//
//  Behaviour is unchanged: same geometry, same colours, same
//  hidden-on-create, same "keep it above the panes on every show".
//

import Cocoa

/// Factory + controls for the source-pane loading overlay.
///
/// The spinner is returned alongside its container because the caller must
/// start and stop it independently of the container's visibility: the
/// `NSProgressIndicator.spinning` style is driven by Core Animation and
/// keeps animating even while the main thread is blocked inside an
/// in-flight `setContent`, which is the whole point of the overlay — it
/// communicates "working", not "frozen".
enum SourceLoadingOverlay {

    /// Built overlay: the container to show/hide and the spinner to
    /// start/stop.
    struct Views {
        let container: NSView
        let spinner: NSProgressIndicator
    }

    /// Build the overlay into `host`, centred on `centeredOn`, and return
    /// its two controllable views. The container starts hidden.
    ///
    /// Returns `nil` when there is nothing to centre on — a pre-layout
    /// call, where installing would produce an unconstrained view.
    static func install(in host: NSView, centeredOn centeredOn: NSView?) -> Views? {
        guard let contentView = centeredOn else { return nil }

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.windowBackgroundColor
            .withAlphaComponent(0.85).cgColor
        container.layer?.cornerRadius = 12
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.separatorColor.cgColor

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.isDisplayedWhenStopped = false
        container.addSubview(spinner)

        let label = NSTextField(labelWithString: "Loading…")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        container.addSubview(label)

        host.addSubview(container, positioned: .above, relativeTo: nil)

        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),

            spinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            spinner.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            spinner.widthAnchor.constraint(equalToConstant: 24),
            spinner.heightAnchor.constraint(equalToConstant: 24),

            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
        ])

        container.isHidden = true
        return Views(container: container, spinner: spinner)
    }
}
