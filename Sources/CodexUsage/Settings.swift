import AppKit
import ServiceManagement
import SwiftUI

/// Registered as on when the app launches.
let showsOpenAIStatusKey = "showsOpenAIStatus"

extension UserDefaults {
	var showsOpenAIStatus: Bool { bool(forKey: showsOpenAIStatusKey) }
}

@MainActor
func makeSettingsWindow(onStatusChange: @escaping () -> Void) -> NSWindow {
	let view = SettingsView(onStatusChange: onStatusChange)
	let window = NSWindow(contentViewController: NSHostingController(rootView: view))
	window.title = "Codex Usage Settings"
	window.styleMask = [.titled, .closable]
	// Reopened from the menu after it's closed.
	window.isReleasedWhenClosed = false
	window.center()
	return window
}

private struct SettingsView: View {
	let onStatusChange: () -> Void
	@State private var openAtLogin = false
	@AppStorage(showsOpenAIStatusKey) private var showsOpenAIStatus = true
	@Environment(\.appearsActive) private var appearsActive

	var body: some View {
		Form {
			Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: setOpenAtLogin))
			Toggle("Show OpenAI system status", isOn: $showsOpenAIStatus)
				.onChange(of: showsOpenAIStatus) { onStatusChange() }
		}
		.formStyle(.grouped)
		.scrollDisabled(true)
		.fixedSize(horizontal: false, vertical: true)
		.frame(width: 380)
		// The login item can also be changed in System Settings.
		.onChange(of: appearsActive, initial: true) {
			if appearsActive {
				openAtLogin = SMAppService.mainApp.status == .enabled
			}
		}
	}

	private func setOpenAtLogin(_ on: Bool) {
		do {
			if on {
				try SMAppService.mainApp.register()
			} else {
				try SMAppService.mainApp.unregister()
			}
		} catch {
			NSApp.presentError(error)
		}
		openAtLogin = SMAppService.mainApp.status == .enabled
	}
}
