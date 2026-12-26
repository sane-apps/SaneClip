import AppKit
import SaneUI
import SwiftUI

enum SnippetAccess {
    case locked, unlocked, lockAfterEditing

    mutating func leave(editing: Bool) {
        guard self != .locked else { return }
        self = editing ? .lockAfterEditing : .locked
    }

    mutating func editorClosed() {
        if self == .lockAfterEditing { self = .locked }
    }

    func showsContent(requiresLock: Bool) -> Bool {
        !requiresLock || self != .locked
    }
}

struct SnippetsSettingsView: View {
    var licenseService: LicenseService?
    @State private var access = SnippetAccess.locked
    @State private var showAddSheet = false
    @State private var showEditSheet = false
    private var editing: Bool { showAddSheet || showEditSheet }

    var body: some View {
        Group {
            if access.showsContent(requiresLock: SettingsModel.shared.requireTouchID) {
                UnlockedSnippetsSettingsView(licenseService: licenseService, showAddSheet: $showAddSheet, showEditSheet: $showEditSheet)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "lock.fill").font(.title)
                    Text("Snippets are locked").font(.headline)
                    Button("Unlock") {
                        (NSApp.delegate as? SaneClipAppDelegate)?.withHistoryAuth { access = .unlocked }
                    }
                    .buttonStyle(ClipActionButtonStyle(prominent: true))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onDisappear { access.leave(editing: editing) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            access.leave(editing: editing)
        }
        .onChange(of: editing) { _, open in
            if !open { access.editorClosed() }
        }
    }
}

private struct UnlockedSnippetsSettingsView: View {
    var licenseService: LicenseService?
    @Binding var showAddSheet: Bool
    @Binding var showEditSheet: Bool
    var clipboardManager: ClipboardManager? = ClipboardManager.shared
    @State private var snippetManager = SnippetManager.shared
    @State private var searchText = ""
    @State private var selectedSnippet: Snippet?

    private var isPro: Bool {
        licenseService?.isPro == true
    }

    var filteredSnippets: [Snippet] {
        snippetManager.search(searchText)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Snippets")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)

            // Pro gate banner for snippets
            if !isPro {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.proUnlock)
                    Text("Snippets require SaneClip Pro")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        if let ls = licenseService {
                            ProUpsellWindow.show(feature: ProFeature.snippets, licenseService: ls)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Pro")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Color.proUnlock)
                    }
                    .buttonStyle(ClipActionButtonStyle())
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.proUnlock.opacity(0.10))

                Divider()
            }

            // Search and create stay together above the compact list.
            HStack(spacing: 12) {
                Label("Search", systemImage: "magnifyingglass")
                    .foregroundStyle(.white)
                TextField("", text: $searchText)
                    .accessibilityLabel("Search snippets")
                    .textFieldStyle(.plain)
                if !searchText.isEmpty {
                    Button(action: { searchText = "" }, label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(clipReadableSecondary)
                    })
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }

                Button(action: {
                    if isPro {
                        showAddSheet = true
                    } else if let ls = licenseService {
                        ProUpsellWindow.show(feature: ProFeature.snippets, licenseService: ls)
                    }
                }, label: {
                    if isPro {
                        Label("Add Snippet", systemImage: "plus")
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                            Text("Add Snippet")
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Pro")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Color.proUnlock)
                    }
                })
                .buttonStyle(ClipActionButtonStyle())
                .controlSize(.small)
                .accessibilityLabel("Add Snippet")
            }
            .padding(8)
            .background(SanePalette.navyTeal)

            Divider()

            if filteredSnippets.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "No Snippets" : "No Results",
                    systemImage: searchText.isEmpty ? "text.quote" : "magnifyingglass",
                    description: Text(
                        searchText.isEmpty
                            ? "Create snippets to quickly paste common text"
                            : "Try a different search"
                    ).foregroundStyle(.white)
                )
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedSnippet) {
                    ForEach(filteredSnippets) { snippet in
                        SnippetRow(
                            snippet: snippet,
                            canPaste: isPro && clipboardManager != nil,
                            onCopy: { copySnippet(snippet) },
                            onPaste: { clipboardManager?.pasteSnippet(snippet) },
                            onEdit: {
                                if isPro {
                                    selectedSnippet = snippet
                                    showEditSheet = true
                                } else if let ls = licenseService {
                                    ProUpsellWindow.show(feature: ProFeature.snippets, licenseService: ls)
                                }
                            }
                        )
                        .tag(snippet)
                        .contextMenu {
                            if isPro {
                                Button("Paste Now") {
                                    clipboardManager?.pasteSnippet(snippet)
                                }
                                .disabled(clipboardManager == nil)
                                Button("Copy for Manual Paste") {
                                    copySnippet(snippet)
                                }
                                Divider()
                                Button("Edit") {
                                    selectedSnippet = snippet
                                    showEditSheet = true
                                }
                                Button("Duplicate") {
                                    duplicateSnippet(snippet)
                                }
                                Divider()
                                Button("Delete", role: .destructive) {
                                    snippetManager.delete(id: snippet.id)
                                }
                            } else {
                                Button("Snippets Pro \u{1F512}") {
                                    if let ls = licenseService {
                                        ProUpsellWindow.show(feature: ProFeature.snippets, licenseService: ls)
                                    }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }

            Divider()

            // Keep the result count visible while scrolling.
            HStack {
                Text(searchText.isEmpty
                    ? "\(snippetManager.snippets.count) snippets"
                    : "\(filteredSnippets.count) of \(snippetManager.snippets.count) snippets")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(clipReadableSecondary)

                Spacer()
            }
            .padding(8)
        }
        .sheet(isPresented: $showAddSheet) {
            SnippetEditorSheet(
                mode: .add,
                onSave: { snippet in
                    snippetManager.add(snippet)
                    showAddSheet = false
                },
                onCancel: { showAddSheet = false }
            )
        }
        .sheet(isPresented: $showEditSheet) {
            if let snippet = selectedSnippet {
                SnippetEditorSheet(
                    mode: .edit(snippet),
                    onSave: { updated in
                        snippetManager.update(updated)
                        showEditSheet = false
                    },
                    onCancel: { showEditSheet = false }
                )
            }
        }
    }

    private func duplicateSnippet(_ snippet: Snippet) {
        let copy = Snippet(
            name: "\(snippet.name) (Copy)",
            template: snippet.template,
            shortcut: nil,
            category: snippet.category
        )
        snippetManager.add(copy)
    }

    private func copySnippet(_ snippet: Snippet) {
        guard !ClipboardManager.isIsolatedAIQAModeEnabled() else { return }
        guard isPro else {
            if let ls = licenseService {
                ProUpsellWindow.show(feature: ProFeature.snippets, licenseService: ls)
            }
            return
        }
        guard let values = promptValuesIfNeeded(for: snippet) else { return }
        let expanded = SnippetManager.shared.expand(snippet: snippet, values: values)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(expanded, forType: .string)
        SnippetManager.shared.incrementUseCount(for: snippet)
    }

    private func promptValuesIfNeeded(for snippet: Snippet) -> [String: String]? {
        let placeholders = SnippetManager.shared.userPlaceholders(in: snippet)
        guard !placeholders.isEmpty else { return [:] }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 8

        var fields: [String: NSTextField] = [:]
        for placeholder in placeholders {
            let label = NSTextField(labelWithString: placeholder)
            let field = NSTextField(string: "")
            field.placeholderString = placeholder
            field.widthAnchor.constraint(equalToConstant: 260).isActive = true

            let row = NSStackView(views: [label, field])
            row.orientation = .horizontal
            row.spacing = 8
            label.widthAnchor.constraint(equalToConstant: 90).isActive = true
            stack.addArrangedSubview(row)
            fields[placeholder] = field
        }

        let alert = NSAlert()
        alert.messageText = "Fill Snippet Placeholders"
        alert.informativeText = "Enter values before copying \(snippet.name)."
        alert.alertStyle = .informational
        alert.accessoryView = stack
        alert.addButton(withTitle: "Copy")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return Dictionary(uniqueKeysWithValues: placeholders.map { ($0, fields[$0]?.stringValue ?? "") })
    }
}

// MARK: - Snippet Row

struct SnippetRow: View {
    let snippet: Snippet
    var canPaste = false
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onEdit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(snippet.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .help(snippet.name)

                Spacer(minLength: 8)

                if snippet.useCount > 0 {
                    Text("\(snippet.useCount)x")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(clipReadableSecondary)
                }

                Button("Copy") {
                    onCopy?()
                }
                .buttonStyle(ClipActionButtonStyle())
                .controlSize(.small)
                .help("Copy this snippet, then press Command-V in an email or document")

                Button("Paste") {
                    onPaste?()
                }
                .buttonStyle(ClipActionButtonStyle())
                .controlSize(.small)
                .disabled(!canPaste)
                .help("Paste this snippet into the frontmost app")

                Button("Edit") { onEdit?() }
                    .buttonStyle(ClipActionButtonStyle())
                    .controlSize(.small)
                    .help("Edit this snippet")
            }

            HStack(spacing: 8) {
                if let category = snippet.category, !category.isEmpty {
                    Text(category)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .layoutPriority(1)
                }
                Text(snippet.template)
                    .font(.system(size: 13))
                    .foregroundStyle(clipReadableSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Snippet Editor Sheet

struct SnippetEditorSheet: View {
    enum Mode {
        case add
        case edit(Snippet)

        var title: String {
            switch self {
            case .add: "New Snippet"
            case .edit: "Edit Snippet"
            }
        }
    }

    let mode: Mode
    let onSave: (Snippet) -> Void
    let onCancel: () -> Void

    @State private var name: String = ""
    @State private var template: String = ""
    @State private var category: String = ""
    @State private var shortcut: String = ""

    private var snippet: Snippet? {
        if case let .edit(existingSnippet) = mode {
            return existingSnippet
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 16) {
            Text(mode.title)
                .font(.headline)

            Form {
                TextField("Name", text: $name)

                TextField("Category (optional)", text: $category)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Template")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)

                    TextEditor(text: $template)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 100)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                }

                // Placeholder help
                VStack(alignment: .leading, spacing: 8) {
                    Text("Placeholders")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)

                    HStack(spacing: 12) {
                        PlaceholderChip(text: "{{date}}", description: "Current date")
                        PlaceholderChip(text: "{{time}}", description: "Current time")
                        PlaceholderChip(text: "{{clipboard}}", description: "Clipboard")
                        PlaceholderChip(text: "{{name}}", description: "User prompt")
                    }
                }

                // Live preview
                if !template.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Preview")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)

                        Text(SnippetManager.shared.expand(
                            snippet: Snippet(name: "", template: template)
                        ))
                        .font(.system(size: 13, design: .monospaced))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.1))
                        .cornerRadius(6)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.visible)

            HStack {
                Button("Cancel") {
                    onCancel()
                }
                .buttonStyle(ClipActionButtonStyle())
                .accessibilityLabel("Cancel")
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Save") {
                    saveSnippet()
                }
                .buttonStyle(SaneActionButtonStyle(prominent: true))
                .accessibilityLabel("Save Snippet")
                .keyboardShortcut(.defaultAction)
                .disabled(name.isEmpty || template.isEmpty)
            }
        }
        .padding()
        .frame(minWidth: 500, minHeight: 520)
        .foregroundStyle(.white)
        .background(SanePalette.navy)
        .onAppear {
            if let existingSnippet = snippet {
                name = existingSnippet.name
                template = existingSnippet.template
                category = existingSnippet.category ?? ""
                shortcut = existingSnippet.shortcut ?? ""
            }
        }
    }

    private func saveSnippet() {
        let newSnippet = Snippet(
            id: snippet?.id ?? UUID(),
            name: name,
            template: template,
            shortcut: shortcut.isEmpty ? nil : shortcut,
            category: category.isEmpty ? nil : category,
            createdAt: snippet?.createdAt ?? Date(),
            lastUsedAt: snippet?.lastUsedAt,
            useCount: snippet?.useCount ?? 0
        )
        onSave(newSnippet)
    }
}

// MARK: - Placeholder Chip

struct PlaceholderChip: View {
    let text: String
    let description: String

    var body: some View {
        VStack(spacing: 2) {
            Text(text)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.blue.opacity(0.2))
                .cornerRadius(4)

            Text(description)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(clipReadableSecondary)
        }
    }
}
