import SwiftUI

struct DownloadRowView: View {
    @ObservedObject var task: DownloadTask
    var onCancel: () -> Void
    var onSelect: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.filename)
                    .font(.headline)
                Text(task.url.absoluteString)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                if !task.isFinished {
                    ProgressView(value: task.progress)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: .infinity)
                    Text(DownloadMetrics.summary(for: task))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if task.isFinished {
                Text("Finished")
                    .foregroundColor(.green)
            } else {
                Button("Cancel") {
                    onCancel()
                }
                .buttonStyle(.bordered)
                .foregroundColor(.red)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect() }
    }
}

struct DownloadsListView: View {
    @ObservedObject var manager: DownloadManager
    @Environment(\.dismiss) var dismiss
    @State private var selectedTask: DownloadTask?
    
    var body: some View {
        NavigationStack {
            List(manager.tasks) { task in
                DownloadRowView(
                    task: task,
                    onCancel: { manager.cancelTask(task) },
                    onSelect: { selectedTask = task }
                )
            }
            .navigationTitle("Downloads")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .sheet(item: $selectedTask) { task in
                DownloadDetailView(task: task)
            }
            .overlay {
                if manager.tasks.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 40))
                            .foregroundColor(.secondary)
                        Text("No Active Downloads")
                            .font(.title3)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .frame(minWidth: 500, minHeight: 400)
    }
}

struct DownloadDetailView: View {
    @ObservedObject var task: DownloadTask
    @Environment(\.dismiss) var dismiss

    private static let bottomAnchor = "log-bottom"
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(task.filename)
                    .font(.headline)
                Spacer()
                Button("Close") {
                    dismiss()
                }
            }
            .padding()
            .background(.ultraThinMaterial)
            
            if !task.isFinished {
                VStack(spacing: 4) {
                    ProgressView(value: task.progress)
                        .progressViewStyle(.linear)
                    Text(DownloadMetrics.summary(for: task))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            
            ScrollViewReader { proxy in
                ScrollView {
                    Text(task.output)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .id(Self.bottomAnchor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
                .onChange(of: task.output) { _ in
                    // Wait one run loop turn so the new text is laid out before scrolling.
                    DispatchQueue.main.async {
                        proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                    }
                }
            }
            
            Divider()
            
            HStack {
                if !task.isFinished {
                    Button("Cancel Download") {
                        task.cancel()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Text("Download Finished")
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding()
        }
        .frame(width: 600, height: 520)
    }
}

// MARK: - Toast

/// Transient notice shown over the browser when a download starts.
struct DownloadToast: Identifiable, Equatable, Sendable {
    let id: UUID
    let message: String

    init(message: String) {
        self.id = UUID()
        self.message = message
    }
}

struct DownloadToastView: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
            Text(message)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary)
        }
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
    }
}

/// Formats the numbers shown next to the progress bar.
private enum DownloadMetrics {
    static func summary(for task: DownloadTask) -> String {
        var parts = ["\(Int(task.progress * 100))%"]

        if task.totalBytes > 0 {
            let downloaded = bytes(task.completedBytes)
            let remaining = bytes(task.totalBytes > task.completedBytes ? task.totalBytes - task.completedBytes : 0)
            parts.append("\(downloaded) downloaded")
            parts.append("\(remaining) remaining")
        }

        if task.downloadSpeed > 0 {
            let speed = ByteCountFormatter.string(fromByteCount: Int64(task.downloadSpeed), countStyle: .file)
            parts.append("\(speed)/s")
        }

        if let remaining = remainingTime(for: task) {
            parts.append("\(remaining) left")
        }

        return parts.joined(separator: " • ")
    }

    private static func bytes(_ count: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    private static func remainingTime(for task: DownloadTask) -> String? {
        guard task.downloadSpeed > 0, task.totalBytes > task.completedBytes else { return nil }

        let seconds = Double(task.totalBytes - task.completedBytes) / Double(task.downloadSpeed)
        guard seconds.isFinite else { return nil }

        let total = Int(seconds.rounded())
        if total >= 3_600 {
            return "\(total / 3_600)h \((total % 3_600) / 60)m"
        }
        if total >= 60 {
            return "\(total / 60)m \(total % 60)s"
        }
        return "\(total)s"
    }
}
