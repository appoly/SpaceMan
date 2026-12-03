import AppKit
import SwiftUI

struct CleanupPanel: View {
    let cleanup: CleanupList
    let cleanUp: (_ permanently: Bool) async -> [CleanupFailure]
    /// Leaves out the list of entries, which is too tall for the strip shown while the inspector is hidden.
    var isCompact = false
    @State private var isConfirming = false
    @State private var failures: [CleanupFailure] = []
    @State private var blockedAppCount = 0
    @Environment(\.openURL) private var openURL
    /// Sizes the list to its rows up to a cap. `fixedSize` would instead demand the rows' height at whatever
    /// width macOS proposes while computing the window's minimum size, pinning the window to full height.
    @State private var entriesHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(isCompact ? itemCount : "Clean Up").font(.headline)
                Spacer()
                Text(cleanup.totalSize.formatted(.byteCount(style: .file)))
                    .font(.headline)
                    .monospacedDigit()
            }

            if !isCompact {
                if cleanup.entries.isEmpty {
                    Text("Tick or right-click items to add them here.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(cleanup.entries) { entry in
                                EntryRow(entry: entry) { cleanup.remove(entry.path) }
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { entriesHeight = $0 }
                    }
                    .frame(height: min(entriesHeight, 180))
                }
            }

            Button {
                blockedAppCount = cleanup.appsBlockedByAppManagement.count
                isConfirming = true
            } label: {
                if cleanup.isCleaning {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                } else {
                    Text("Clean Up…").frame(maxWidth: .infinity)
                }
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .disabled(cleanup.entries.isEmpty || cleanup.isCleaning)
        }
        .padding(.horizontal)
        .padding(.vertical, isCompact ? 10 : 16)
        .confirmationDialog(confirmationTitle, isPresented: $isConfirming) {
            switch (cleanup.includesTrash, cleanup.includesItemsBesidesTrash) {
            case (true, false):
                Button("Empty Trash", role: .destructive) { run(permanently: true) }
            case (true, true):
                Button("Empty Trash, Move Others to Trash") { run(permanently: false) }
                Button("Delete All Immediately", role: .destructive) { run(permanently: true) }
            case (false, _):
                Button("Move to Trash") { run(permanently: false) }
                Button("Delete Immediately", role: .destructive) { run(permanently: true) }
            }
            if blockedAppCount > 0 {
                Button("Open App Management Settings") { openURL(PrivacySettings.appManagement.url) }
            }
        } message: {
            Text(confirmationMessage)
        }
        .alert("Some items couldn't be removed", isPresented: hasFailures) {
            if failures.contains(where: \.isApp) {
                Button("Open App Management Settings") {
                    openURL(PrivacySettings.appManagement.url)
                    failures = []
                }
            }
            Button("OK") { failures = [] }
        } message: {
            Text(failures.map { "\($0.path.abbreviatingWithTilde): \($0.message)" }.joined(separator: "\n\n"))
        }
    }

    private var hasFailures: Binding<Bool> {
        Binding { !failures.isEmpty } set: { isPresented in
            if !isPresented {
                failures = []
            }
        }
    }

    private var confirmationMessage: String {
        let trash = "Everything currently in the Trash will be deleted permanently. This can't be undone."
        let others = "Moving to the Trash frees the space once you empty it. Deleting immediately can't be undone."
        let message = switch (cleanup.includesTrash, cleanup.includesItemsBesidesTrash) {
        case (true, false): trash
        case (true, true): trash + "\n\nFor the other items: " + others
        case (false, _): others
        }
        return blockedAppCount > 0 ? message + "\n\n" + appManagementNote : message
    }

    private var appManagementNote: String {
        let apps = blockedAppCount == 1 ? "1 app" : "\(blockedAppCount) apps"
        return "SpaceMan doesn't have App Management permission, so it can only move \(apps) to the Trash, " +
            "not delete them immediately. Grant it in System Settings, then relaunch SpaceMan."
    }

    private var itemCount: String {
        cleanup.entries.count == 1 ? "1 item" : "\(cleanup.entries.count) items"
    }

    private var confirmationTitle: String {
        let count = cleanup.entries.count
        let size = cleanup.totalSize.formatted(.byteCount(style: .file))
        return "Clean up \(count) \(count == 1 ? "item" : "items") (\(size))?"
    }

    private func run(permanently: Bool) {
        Task {
            failures = await cleanUp(permanently)
        }
    }
}

private struct EntryRow: View {
    let entry: CleanupEntry
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).lineLimit(1)
                Text(entry.path.abbreviatingWithTilde)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Text(entry.size.formatted(.byteCount(style: .file)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button("Remove", systemImage: "xmark.circle.fill", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
        }
        .help(entry.path)
    }
}

/// Why the selected row can't be ticked, so a disabled tick box is never a mystery.
struct CleanupEligibilityNote: View {
    let item: StorageItem?
    let cleanup: CleanupList
    var isPadded = true

    var body: some View {
        if let note {
            Label(note, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(isPadded ? 16 : 0)
        }
    }

    private var note: String? {
        guard let item, let path = item.path else { return nil }
        let eligibility = cleanup.eligibility(of: item)
        guard eligibility.showsCheckbox else { return nil }
        if case let .includedViaAncestor(ancestor) = cleanup.inclusion(of: path) {
            return "Already included via \(ancestor.abbreviatingWithTilde)."
        }
        return eligibility.reason
    }
}

/// Adds the item, or everything in it, to the Clean Up list; used both as menu items and as the inspector's buttons.
struct CleanupActions: View {
    let item: StorageItem
    let cleanup: CleanupList
    /// The inspector leaves it out, as there it's practically the same as adding the item itself.
    var includesSelectAll = true

    var isEmpty: Bool {
        !showsToggle && !showsSelectAll
    }

    var body: some View {
        let eligibility = cleanup.eligibility(of: item)
        if showsToggle, let path = item.path {
            switch cleanup.inclusion(of: path) {
            case .included:
                Button("Remove from Clean Up") { cleanup.remove(path) }
            case .includedViaAncestor:
                Button("Included via an Enclosing Folder") {}.disabled(true)
            case .excluded:
                Button("Add to Clean Up") { cleanup.add(item) }
                    .disabled(eligibility != .eligible)
            }
        }
        if showsSelectAll {
            Button("Select All for Clean Up") { cleanup.addAll(in: item) }
                .disabled(cleanup.addableItems(in: item).isEmpty)
        }
    }

    private var showsSelectAll: Bool {
        includesSelectAll && item.children != nil
    }

    private var showsToggle: Bool {
        item.path != nil && cleanup.eligibility(of: item).showsCheckbox
    }
}

extension View {
    /// Fades what a clean-up would remove, matching the chart's faded segments.
    func fadedForCleanup(_ isIncluded: Bool) -> some View {
        opacity(isIncluded ? CleanupList.includedOpacity : 1)
    }
}

extension CleanupList {
    static let includedOpacity = 0.3
}

/// An item's context menu, shared by the table and the chart.
struct ItemMenuItems: View {
    let item: StorageItem
    let cleanup: CleanupList

    var body: some View {
        let actions = CleanupActions(item: item, cleanup: cleanup)
        if let path = item.path {
            Button("Reveal in Finder") { NSWorkspace.shared.revealInFinder(path) }
            Button("Copy Path") { NSPasteboard.general.copy(path) }
            if !actions.isEmpty {
                Divider()
            }
        }
        actions
    }
}
