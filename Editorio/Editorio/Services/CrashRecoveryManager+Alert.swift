//
//  CrashRecoveryManager+Alert.swift
//  Editorio
//
//  The launch-time "Recovered Documents Found" alert, moved out of
//  CrashRecoveryManager.swift (§6: the service reached its 200-line cap with
//  the N6r content-keyed snapshot rule). Pure presentation over the manager's
//  public restoreAll / discardAll.
//

import Cocoa

extension CrashRecoveryManager {

    /// Present recovery UI at launch. Shows an alert listing recovered
    /// documents and offers Restore All / Discard All.
    func presentRecoveryAlert(entries: [RecoveryEntry]) {
        let alert = NSAlert()
        alert.messageText = "Recovered Documents Found"

        let count = entries.count
        let noun = count == 1 ? "document" : "documents"
        var info = "Editorio found \(count) unsaved \(noun) from a previous session.\n\n"

        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short

        for (i, entry) in entries.prefix(10).enumerated() {
            let name: String
            if let urlString = entry.documentURL, let url = URL(string: urlString) {
                name = url.lastPathComponent
            } else {
                name = "Untitled"
            }
            info += "\(i + 1). \(name) — \(formatter.string(from: entry.timestamp))\n"
        }
        if entries.count > 10 {
            info += "… and \(entries.count - 10) more."
        }

        alert.informativeText = info
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Restore All")
        alert.addButton(withTitle: "Discard All")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            restoreAll(entries)
        default:
            discardAll()
        }
    }
}
