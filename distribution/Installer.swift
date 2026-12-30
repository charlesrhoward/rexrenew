import AppKit

// No administrator privileges or network access. The same payload runs in the unattended tests.
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
let dialog = NSAlert()
dialog.messageText = "Rexrenew for Mac"
dialog.informativeText = "Install or update Rexrenew in your Applications folder. Your checkpoints and login settings carry over. Uninstall removes the app, command and scheduled jobs while keeping your data."
dialog.addButton(withTitle: "Install or Update")
dialog.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
dialog.addButton(withTitle: "Uninstall…")
let choice = dialog.runModal()
let remove = choice == .alertThirdButtonReturn
if remove {
    let confirm = NSAlert()
    confirm.alertStyle = .warning
    confirm.messageText = "Remove Rexrenew from this Mac?"
    confirm.informativeText = "Automatic saves and recovery will stop. Rex sessions stay open."
    confirm.addButton(withTitle: "Cancel")
    confirm.addButton(withTitle: "Uninstall")
    guard confirm.runModal() == .alertSecondButtonReturn else { exit(0) }
} else if choice != .alertFirstButtonReturn { exit(0) }
let folder = Bundle.main.resourceURL!.appendingPathComponent("payload")
let command = Process()
command.executableURL = URL(fileURLWithPath: "/bin/zsh")
command.arguments = remove
    ? [folder.appendingPathComponent("bin/rexrenew-uninstall").path, "--yes"]
    : [folder.appendingPathComponent("install.sh").path, "--app"]
let output = Pipe()
command.standardOutput = output
command.standardError = output
let progress = NSAlert()
progress.messageText = remove ? "Removing Rexrenew…" : "Installing Rexrenew…"
let spinner = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 240, height: 14))
spinner.isIndeterminate = true
spinner.startAnimation(nil)
progress.accessoryView = spinner
progress.window.center()
progress.window.makeKeyAndOrderFront(nil)
DispatchQueue.global().async {
    let success: Bool
    let detail: String
    do {
        try command.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        success = command.terminationStatus == 0
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        detail = lines.suffix(success ? 1 : 5).joined(separator: "\n")
    } catch {
        success = false
        detail = error.localizedDescription
    }
    DispatchQueue.main.async {
        progress.window.orderOut(nil)
        let done = NSAlert()
        done.messageText = success ? (remove ? "Rexrenew removed" : "Rexrenew installed") : "Couldn’t finish"
        done.informativeText = detail
        done.alertStyle = success ? .informational : .warning
        done.runModal()
        app.terminate(nil)
    }
}
app.run()
