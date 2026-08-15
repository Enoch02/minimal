//
//  SettingsView.swift
//  Minimal
//
//  Created by Enoch Adesanya on 30/05/2026.
//

import SwiftUI

struct SettingsView: View {
	@AppStorage("terminateDownloadsOnQuit") var terminateDownloadsOnQuit: Bool = true
	@AppStorage("urlToLoadOnStart") var urlToLoad: String = ""
	@AppStorage("appTheme") var appTheme: String = "system"
	@AppStorage("askForDownloadLocation") var askForDownloadLocation: Bool = false
	@AppStorage("defaultDownloadDirectory") var defaultDownloadDirectory: String = ""
	@AppStorage("aria2MaxConnectionsPerServer") var maxConnectionsPerServer: Int = 5
	@AppStorage("aria2SplitConnections") var splitConnections: Int = 5
	@AppStorage("aria2MinSplitSize") var minSplitSize: String = "1M"
	@ObservedObject private var userAgentManager = UserAgentManager.shared
	
	@State private var urlBuffer: String = ""
	
	private var displayDownloadDirectory: String {
		defaultDownloadDirectory.isEmpty
			? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!.path
			: defaultDownloadDirectory
	}
	
	var body: some View {
		TabView {
			Form {
				Toggle(
					"Terminate downloads on quit",
					isOn: $terminateDownloadsOnQuit
				)
				.help("If enabled, all active aria2 processes will be killed when the app is closed.")
				
				Picker("App Theme", selection: $appTheme) {
					Text("System").tag("system")
					Text("Light").tag("light")
					Text("Dark").tag("dark")
				}
				.pickerStyle(SegmentedPickerStyle())
			}
			.tabItem {
				Label("General", systemImage: "gearshape")
			}
			
			Form {
				TextField("Default Page:", text: $urlBuffer)
					.help("Set the web page to load as soon as the browser opens")
					.autocorrectionDisabled()
					.overlay(alignment: .trailing) {
						if !urlBuffer.isEmpty {
							let isValid = validateURL(urlBuffer) == .valid
							
							Image(systemName: isValid ? "checkmark.circle.fill" : "xmark.circle.fill")
								.foregroundStyle(isValid ? .green : .red)
								.padding(.trailing, 6)
						}
					}
					.onSubmit {
						if validateURL(urlBuffer) == .valid {
							urlToLoad = urlBuffer
						} else {
							urlBuffer = urlToLoad
						}
					}
				
				if let message = validationMessage(validateURL(urlBuffer)) {
					Label(message, systemImage: "exclamationmark.triangle.fill")
						.font(.caption)
						.foregroundStyle(.red)
						.transition(.opacity.combined(with: .move(edge: .top)))
				}
				
				Divider()
				
				Picker("User Agent", selection: $userAgentManager.selectedPresetID) {
					Text("Default (Safari)").tag(UserAgentPresets.defaultID)
					ForEach(UserAgentPresets.all) { preset in
						Text(preset.displayName).tag(preset.id)
					}
					Text("Custom...").tag(UserAgentPresets.customID)
				}
				.help("The user agent sent to websites. Default uses WebKit's built-in value.")
				
				if userAgentManager.selectedPresetID == UserAgentPresets.customID {
					HStack {
						Text("Custom UA:")
						TextField("e.g. Mozilla/5.0 ...", text: $userAgentManager.customValue)
							.font(.system(.body, design: .monospaced))
							.autocorrectionDisabled()
					}
				}
			}
			.tabItem {
				Label("Browser", systemImage: "network")
			}
			
			VStack {
				Toggle(
					"Ask for download location each time",
					isOn: $askForDownloadLocation
				)
				.help("If enabled, a folder picker will appear for every download.")
				
				HStack {
					VStack(alignment: .leading, spacing: 2) {
						Text("Default download directory:")
							.font(.caption)
							.foregroundColor(.secondary)
						Text(displayDownloadDirectory)
							.font(.callout)
							.lineLimit(1)
							.truncationMode(.middle)
					}
					
					Spacer()
					
					Button("Change...") {
						pickDownloadDirectory()
					}
					
					if !defaultDownloadDirectory.isEmpty {
						Button("Reset") {
							defaultDownloadDirectory = ""
						}
						.buttonStyle(.borderless)
						.foregroundColor(.secondary)
					}
                }
				
				Divider()
				
				Stepper("Max connections per server: \(maxConnectionsPerServer)", value: $maxConnectionsPerServer, in: 1...16)
					.help("aria2c --max-connection-per-server")
				
				Stepper("Split connections: \(splitConnections)", value: $splitConnections, in: 1...16)
					.help("aria2 --split")
				
				HStack {
					Text("Min split size:")
					TextField("", text: $minSplitSize)
						.frame(width: 120)
					Text("e.g. 1M, 512K, 2M")
						.font(.caption)
						.foregroundColor(.secondary)
				}
				.help("aria2 --min-split-size")
			}
			.tabItem {
				Label("Downloads", systemImage: "arrow.down.circle")
			}
		}
		.padding()
		.frame(width: 400, height: 340)
		.preferredColorScheme(appTheme == "light" ? .light : appTheme == "dark" ? .dark : nil)
		.onAppear {
			urlBuffer = urlToLoad
		}
	}
	
	private func pickDownloadDirectory() {
		let panel = NSOpenPanel()
		panel.canChooseFiles = false
		panel.canChooseDirectories = true
		panel.canCreateDirectories = true
		panel.message = "Choose default download directory"
		panel.prompt = "Select"
		guard panel.runModal() == .OK, let url = panel.url else { return }
		defaultDownloadDirectory = url.path
	}
}

#Preview {
	SettingsView()
}
