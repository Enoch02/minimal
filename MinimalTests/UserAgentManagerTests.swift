import Foundation
import Testing
@testable import Minimal

struct UserAgentManagerTests {
	private func makeDefaults() -> UserDefaults {
		let suiteName = "UserAgentManagerTests-\(UUID().uuidString)"
		return UserDefaults(suiteName: suiteName)!
	}

	@Test func defaultPresetUsesWebKitDefault() {
		let manager = UserAgentManager(defaults: makeDefaults())
		#expect(manager.selectedPresetID == UserAgentPresets.defaultID)
		#expect(manager.resolvedValue == nil)
	}

	@Test func selectingPresetResolvesToItsValue() {
		let defaults = makeDefaults()
		let manager = UserAgentManager(defaults: defaults)
		manager.selectedPresetID = "chrome-mac"
		#expect(manager.resolvedValue == UserAgentPresets.preset(id: "chrome-mac")?.value)
		#expect(defaults.string(forKey: "userAgentPreset") == "chrome-mac")
	}

	@Test func customUserAgentIsTrimmed() {
		let manager = UserAgentManager(defaults: makeDefaults())
		manager.selectedPresetID = UserAgentPresets.customID
		manager.customValue = "  MyAgent/1.0  "
		#expect(manager.resolvedValue == "MyAgent/1.0")
	}

	@Test func emptyCustomUserAgentFallsBackToDefault() {
		let manager = UserAgentManager(defaults: makeDefaults())
		manager.selectedPresetID = UserAgentPresets.customID
		manager.customValue = "   "
		#expect(manager.resolvedValue == nil)
	}

	@Test func persistsSelectionAcrossInstances() {
		let defaults = makeDefaults()
		let manager = UserAgentManager(defaults: defaults)
		manager.selectedPresetID = "firefox-mac"
		manager.customValue = "MyAgent/2.0"

		let reloaded = UserAgentManager(defaults: defaults)
		#expect(reloaded.selectedPresetID == "firefox-mac")
		#expect(reloaded.resolvedValue == UserAgentPresets.preset(id: "firefox-mac")?.value)
	}

	@Test func unknownStoredPresetFallsBackToDefault() {
		let defaults = makeDefaults()
		defaults.set("not-a-real-preset", forKey: "userAgentPreset")
		let manager = UserAgentManager(defaults: defaults)
		#expect(manager.selectedPresetID == UserAgentPresets.defaultID)
		#expect(manager.resolvedValue == nil)
	}

	// MARK: - Per-Tab Override Helpers

	@Test func presetLookupByValue() {
		#expect(UserAgentPresets.preset(value: "curl/8.7.1")?.id == "curl")
		#expect(UserAgentPresets.preset(value: "nope") == nil)
	}

	@Test func shortNameMatchesKnownPreset() {
		let chrome = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
		#expect(UserAgentPresets.shortName(for: chrome) == "Chrome")
		#expect(UserAgentPresets.shortName(for: "curl/8.7.1") == "curl")
	}

	@Test func shortNameForUnknownValueIsCustom() {
		#expect(UserAgentPresets.shortName(for: "MyAgent/9.9") == "Custom")
	}

	@Test func perTabOverrideTakesPrecedenceOverGlobal() {
		#expect(UserAgentManager.effective(override: "MyAgent/1.0", global: "Chrome") == "MyAgent/1.0")
		#expect(UserAgentManager.effective(override: nil, global: "Chrome") == "Chrome")
		#expect(UserAgentManager.effective(override: nil, global: nil) == nil)
	}
}
