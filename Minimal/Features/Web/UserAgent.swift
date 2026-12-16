import Combine
import Foundation

// MARK: - Presets

struct UserAgentPreset: Identifiable, Equatable {
	let id: String
	let displayName: String
	let value: String
}

enum UserAgentPresets {
	static let defaultID = "default"
	static let customID = "custom"

	static let all: [UserAgentPreset] = [
		UserAgentPreset(
			id: "chrome-mac",
			displayName: "Chrome (macOS)",
			value: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
		),
		UserAgentPreset(
			id: "chrome-windows",
			displayName: "Chrome (Windows)",
			value: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
		),
		UserAgentPreset(
			id: "firefox-mac",
			displayName: "Firefox (macOS)",
			value: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:127.0) Gecko/20100101 Firefox/127.0"
		),
		UserAgentPreset(
			id: "edge-mac",
			displayName: "Edge (macOS)",
			value: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.0.0"
		),
		UserAgentPreset(
			id: "safari-ios",
			displayName: "Safari (iPhone)",
			value: "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
		),
		UserAgentPreset(
			id: "googlebot",
			displayName: "Googlebot",
			value: "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
		),
		UserAgentPreset(
			id: "curl",
			displayName: "curl",
			value: "curl/8.7.1"
		),
	]

	static func preset(id: String) -> UserAgentPreset? {
		all.first { $0.id == id }
	}

	static func preset(value: String) -> UserAgentPreset? {
		all.first { $0.value == value }
	}

	/// Short badge label for the tab-bar indicator.
	/// Known presets map to their first display word (e.g. "Chrome"),
	/// anything else is labelled "Custom".
	static func shortName(for value: String) -> String {
		if let preset = preset(value: value) {
			return preset.displayName.components(separatedBy: " ").first ?? "UA"
		}
		return "Custom"
	}
}

// MARK: - Manager

/// Singleton holding the selected user agent, persisted to UserDefaults.
/// The active web views observe `resolvedValue` so changing the setting
/// applies immediately to every tab.
final class UserAgentManager: ObservableObject {
	static let shared = UserAgentManager()

	private static let presetKey = "userAgentPreset"
	private static let customKey = "customUserAgent"

	private let defaults: UserDefaults

	@Published var selectedPresetID: String {
		didSet {
			defaults.set(selectedPresetID, forKey: Self.presetKey)
			refreshResolvedValue()
		}
	}

	@Published var customValue: String {
		didSet {
			defaults.set(customValue, forKey: Self.customKey)
			refreshResolvedValue()
		}
	}

	/// The user agent string to apply to web views.
	/// `nil` means "use WebKit's default".
	@Published private(set) var resolvedValue: String?

	/// Resolves the UA a web view should use: a per-tab override wins,
	/// otherwise the global setting applies (which may itself be `nil` =
	/// WebKit default).
	static func effective(override: String?, global: String?) -> String? {
		override ?? global
	}

	private convenience init() {
		self.init(defaults: .standard)
	}

	/// Creates a manager backed by the given store (injectable for tests).
	init(defaults: UserDefaults) {
		self.defaults = defaults
		let storedPreset = defaults.string(forKey: Self.presetKey) ?? UserAgentPresets.defaultID
		let isKnownPreset = storedPreset == UserAgentPresets.customID
			|| UserAgentPresets.preset(id: storedPreset) != nil
		selectedPresetID = isKnownPreset ? storedPreset : UserAgentPresets.defaultID
		customValue = defaults.string(forKey: Self.customKey) ?? ""
		refreshResolvedValue()
	}

	private func refreshResolvedValue() {
		if selectedPresetID == UserAgentPresets.defaultID {
			resolvedValue = nil
		} else if selectedPresetID == UserAgentPresets.customID {
			let trimmed = customValue.trimmingCharacters(in: .whitespacesAndNewlines)
			resolvedValue = trimmed.isEmpty ? nil : trimmed
		} else {
			resolvedValue = UserAgentPresets.preset(id: selectedPresetID)?.value
		}
	}
}
