import SaneUI
import SwiftUI

/// The expandable filter row (date / type / collection / tag pickers + saved
/// presets), shown under the search bar when filters are toggled on.
///
/// The four menus need about 480 pt in one row. The popover is 320 pt and the
/// floating window can be 300 pt, so there they stack two by two and every menu
/// stays whole and in view. A sideways scroller used to hide two of them.
struct HistoryFilterBar: View {
    @Binding var dateFilter: DateFilter
    @Binding var contentTypeFilter: ContentTypeFilter
    @Binding var selectedCollection: String
    @Binding var selectedTag: String
    @Binding var savedPresets: [HistoryFilterPreset]
    @Binding var showSavePresetSheet: Bool
    @Binding var presetName: String
    let allCollections: [String]
    let allTags: [String]
    let hasActiveFilters: Bool
    let onApplyPreset: (HistoryFilterPreset) -> Void
    let onPersistPresets: () -> Void
    let onClearFilters: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                datePicker.fillsMenuWidth().frame(width: 110)
                typePicker.fillsMenuWidth().frame(width: 90)
                collectionPicker.fillsMenuWidth().frame(width: 140)
                tagPicker.fillsMenuWidth().frame(width: 120)
                savedMenu
                Spacer(minLength: 0)
                actions
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    datePicker.fillsMenuWidth()
                    typePicker.fillsMenuWidth()
                }
                HStack(spacing: 8) {
                    collectionPicker.fillsMenuWidth()
                    tagPicker.fillsMenuWidth()
                }
                HStack(spacing: 12) {
                    savedMenu
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(.background.tertiary)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var datePicker: some View {
        Picker("Date", selection: $dateFilter) {
            ForEach(DateFilter.allCases, id: \.self) { filter in
                Text(filter.rawValue).tag(filter)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private var typePicker: some View {
        Picker("Type", selection: $contentTypeFilter) {
            ForEach(ContentTypeFilter.allCases, id: \.self) { filter in
                Text(filter.rawValue).tag(filter)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private var collectionPicker: some View {
        Picker("Collection", selection: $selectedCollection) {
            ForEach(allCollections, id: \.self) { collection in
                Text(collection).tag(collection)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private var tagPicker: some View {
        Picker("Tag", selection: $selectedTag) {
            ForEach(allTags, id: \.self) { tag in
                Text(tag).tag(tag)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    @ViewBuilder private var savedMenu: some View {
        if !savedPresets.isEmpty {
            Menu("Saved") {
                ForEach(savedPresets) { preset in
                    Button(preset.name) { onApplyPreset(preset) }
                }
                Divider()
                Button("Clear Saved Presets") {
                    savedPresets = []
                    onPersistPresets()
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    @ViewBuilder private var actions: some View {
        if hasActiveFilters {
            Button("Clear Filters") { onClearFilters() }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.clipBlue)
                .fixedSize()
        }
        Button("Save Current") {
            presetName = ""
            showSavePresetSheet = true
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(Color.clipBlue)
        .fixedSize()
    }
}

extension View {
    /// Stretches a menu to the width it is given, so stacked menus share both edges.
    /// Before macOS 26 a menu keeps its own width; there it lines up on one side.
    @ViewBuilder func fillsMenuWidth(fallback alignment: Alignment = .leading) -> some View {
        if #available(macOS 26.0, *) {
            buttonSizing(.flexible).frame(maxWidth: .infinity)
        } else {
            frame(maxWidth: .infinity, alignment: alignment)
        }
    }
}
