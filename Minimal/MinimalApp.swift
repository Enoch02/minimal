//
//  MinimalApp.swift
//  Minimal
//
//  Created by Enoch Adesanya on 18/05/2026.
//

import SwiftUI

@main
struct MinimalApp: App {
	@NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
	@AppStorage("appTheme") var appTheme: String = "system"
	@AppStorage("urlToLoadOnStart") var startupURL: String = "https://example.com"
	@FocusedValue(\.tabManager) var focusedTabManager
	
	init() {
		UserDefaults.standard.register(defaults: [
			"urlToLoadOnStart": "https://example.com",
			"askForDownloadLocation": false,
			"defaultDownloadDirectory": FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!.path,
			"aria2MaxConnectionsPerServer": 1,
			"aria2SplitConnections": 5,
			"aria2MinSplitSize": "1M",
			"userAgentPreset": "default",
			"customUserAgent": ""
		])
	}
	
	var body: some Scene {
		WindowGroup {
			BrowserView(startupURL: startupURL)
				.preferredColorScheme(
					appTheme == "light" ? .light
					: appTheme == "dark" ? .dark : nil
				)
		}
		.commands {
			CommandGroup(after: .newItem) {
				Button("New Tab") {
					focusedTabManager?.addTab()
				}
				.keyboardShortcut("t", modifiers: .command)
				
				Button("New Incognito Tab") {
					focusedTabManager?.addIncognitoTab()
				}
				.keyboardShortcut("n", modifiers: [.command, .shift])
				
				Button("Close Tab") {
					if let manager = focusedTabManager {
						if manager.tabs.count > 1 {
							manager.closeTab(manager.selectedTab)
						}
					}
				}
				.keyboardShortcut("w", modifiers: .command)
				.disabled(
					(focusedTabManager?.tabs.count ?? 0) <= 1
				)
			}
		}
		
		Settings {
			SettingsView()
		}
	}
}

class AppDelegate: NSObject, NSApplicationDelegate {
	func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
		Aria2ProcessRegistry.shared.terminateAll()
		
		return .terminateNow
	}
}
