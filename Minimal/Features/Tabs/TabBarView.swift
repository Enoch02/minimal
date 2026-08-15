import SwiftUI

struct TabBarView: View {
	@ObservedObject var tabManager: TabManager
	
	var body: some View {
		HStack(spacing: 0) {
			ScrollView(.horizontal, showsIndicators: false) {
				HStack(spacing: 2) {
					ForEach(tabManager.tabs) { tab in
						TabItemView(
							webViewStore: tab.webViewStore,
							isIncognito: tab.isIncognito,
							isSelected: tab.id == tabManager.selectedTabID,
							canClose: tabManager.tabs.count > 1,
							onSelect: { tabManager.selectTab(tab) },
							onClose: { tabManager.closeTab(tab) }
						)
					}
				}
				.padding(.horizontal, 4)
			}
			
			Divider()
				.frame(height: 20)
				.padding(.horizontal, 4)
			
			Button(action: { tabManager.addTab() }) {
				Image(systemName: "plus")
					.font(.system(size: 12, weight: .medium))
					.frame(width: 28, height: 28)
					.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.padding(.trailing, 8)
			.help("New Tab")
		}
		.frame(height: 36)
		.background(.bar)
	}
}

// MARK: - Individual Tab Item

private struct TabItemView: View {
	@ObservedObject var webViewStore: WebViewStore
	let isIncognito: Bool
	let isSelected: Bool
	let canClose: Bool
	let onSelect: () -> Void
	let onClose: () -> Void
	
	@State private var isHovering = false
	@State private var showCustomUAEditor = false
	@State private var customUABuffer = ""
	
	private var displayTitle: String {
		let title = webViewStore.title
		if !title.isEmpty { return title }
		let url = webViewStore.currentURL
		if !url.isEmpty { return url }
		return "New Tab"
	}
	
	var body: some View {
		HStack(spacing: 4) {
			if isIncognito {
				Image(systemName: "eye.slash")
					.font(.system(size: 10))
					.foregroundStyle(.secondary)
			}
			
			Text(displayTitle)
				.font(.system(size: 12))
				.lineLimit(1)
				.truncationMode(.tail)
				.frame(maxWidth: 180, alignment: .leading)
			
			userAgentMenu
			
			if canClose && (isSelected || isHovering) {
				Button(action: onClose) {
					Image(systemName: "xmark")
						.font(.system(size: 8, weight: .bold))
						.foregroundStyle(.secondary)
						.frame(width: 16, height: 16)
						.contentShape(Circle())
				}
				.buttonStyle(.plain)
			} else if canClose {
				Color.clear
					.frame(width: 16, height: 16)
			}
		}
		.padding(.horizontal, 10)
		.padding(.vertical, 6)
		.background(
			RoundedRectangle(cornerRadius: 6)
				.fill(tabBackground)
		)
		.onHover { hovering in
			isHovering = hovering
		}
		.onTapGesture {
			onSelect()
		}
	}
	
	private var tabBackground: some ShapeStyle {
		if isSelected {
			return AnyShapeStyle(Color.accentColor.opacity(0.15))
		} else if isHovering {
			return AnyShapeStyle(Color.secondary.opacity(0.1))
		} else {
			return AnyShapeStyle(Color.clear)
		}
	}
	
	// MARK: - Per-Tab User Agent
	
	private var userAgentMenu: some View {
		Menu {
			Button("Default (Follow Global)") {
				webViewStore.userAgentOverride = nil
			}
			
			Divider()
			
			ForEach(UserAgentPresets.all) { preset in
				Button(preset.displayName) {
					webViewStore.userAgentOverride = preset.value
				}
			}
			
			Divider()
			
			Button("Custom…") {
				customUABuffer = webViewStore.userAgentOverride ?? ""
				showCustomUAEditor = true
			}
		} label: {
			HStack(spacing: 3) {
				Image(systemName: "globe")
					.font(.system(size: 9))
				if let override = webViewStore.userAgentOverride {
					Text(UserAgentPresets.shortName(for: override))
						.font(.system(size: 9, weight: .medium))
				}
			}
			.foregroundStyle(
				webViewStore.userAgentOverride == nil ? Color.secondary : Color.accentColor
			)
			.padding(.horizontal, 4)
			.padding(.vertical, 2)
			.background(
				RoundedRectangle(cornerRadius: 4)
					.fill(Color.secondary.opacity(0.12))
			)
			.help(userAgentHelp)
		}
		.menuStyle(.borderlessButton)
		.fixedSize()
		.alert("Custom User Agent", isPresented: $showCustomUAEditor) {
			TextField("User agent string", text: $customUABuffer)
			Button("Cancel", role: .cancel) {}
			Button("Save") {
				let trimmed = customUABuffer.trimmingCharacters(in: .whitespacesAndNewlines)
				webViewStore.userAgentOverride = trimmed.isEmpty ? nil : trimmed
			}
		} message: {
			Text("Applies only to this tab.")
		}
	}
	
	private var userAgentHelp: String {
		guard let override = webViewStore.userAgentOverride else {
			return "User agent: Default (follows global setting)"
		}
		return "User agent: \(override)"
	}
}
