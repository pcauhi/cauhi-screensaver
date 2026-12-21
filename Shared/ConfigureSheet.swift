import AppKit

/// The Options sheet: which look of the site to show, and how fast.
final class ConfigureSheetController: NSObject {
    var onSave: (() -> Void)?
    private var window: NSWindow?
    private let lookPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let speedPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    func makeWindow() -> NSWindow {
        if let window { load(); return window }

        let width: CGFloat = 420, height: CGFloat = 190
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.title = "Cauhi"
        // The screen saver host asks for this sheet again on every Options
        // click, so it must survive being closed.
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

        let title = NSTextField(labelWithString: "Cauhi")
        title.font = .boldSystemFont(ofSize: 13)
        title.frame = NSRect(x: 20, y: height - 36, width: width - 40, height: 18)
        let note = NSTextField(labelWithString: "The binary background from cauhi.com.")
        note.textColor = .secondaryLabelColor
        note.frame = NSRect(x: 20, y: height - 58, width: width - 40, height: 18)

        lookPopup.addItems(withTitles: LookChoice.allCases.map(\.title))
        speedPopup.addItems(withTitles: Speed.allCases.map(\.title))
        let lookLabel = NSTextField(labelWithString: "Look:")
        lookLabel.alignment = .right
        lookLabel.frame = NSRect(x: 20, y: height - 92, width: 70, height: 18)
        lookPopup.frame = NSRect(x: 96, y: height - 97, width: 270, height: 26)
        let speedLabel = NSTextField(labelWithString: "Speed:")
        speedLabel.alignment = .right
        speedLabel.frame = NSRect(x: 20, y: height - 124, width: 70, height: 18)
        speedPopup.frame = NSRect(x: 96, y: height - 129, width: 270, height: 26)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.bezelStyle = .push
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: width - 200, y: 14, width: 90, height: 32)
        let ok = NSButton(title: "OK", target: self, action: #selector(save))
        ok.bezelStyle = .push
        ok.keyEquivalent = "\r"
        ok.frame = NSRect(x: width - 106, y: 14, width: 90, height: 32)

        for v in [title, note, lookLabel, lookPopup, speedLabel, speedPopup, cancel, ok] as [NSView] {
            content.addSubview(v)
        }
        window.contentView = content

        self.window = window
        load()
        return window
    }

    private func load() {
        let s = Settings.load()
        lookPopup.selectItem(at: s.look.rawValue)
        speedPopup.selectItem(at: s.speed.rawValue)
    }

    private func close() {
        guard let window else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            // Shown outside a parent window (as System Settings can do):
            // end any modal session for it and hide it, but keep it alive.
            NSApp.endSheet(window)
            window.orderOut(nil)
        }
    }

    @objc private func cancel() {
        close()
    }

    @objc private func save() {
        var s = Settings()
        s.look = LookChoice(rawValue: lookPopup.indexOfSelectedItem) ?? .automatic
        s.speed = Speed(rawValue: speedPopup.indexOfSelectedItem) ?? .site
        s.save()
        // Every running copy of the saver (thumbnail, preview, each screen)
        // reloads the settings, not just the one that showed this sheet.
        DistributedNotificationCenter.default().postNotificationName(
            Settings.changedNotification, object: nil, userInfo: nil, deliverImmediately: true
        )
        onSave?()
        close()
    }
}
