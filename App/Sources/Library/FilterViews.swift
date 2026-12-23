import MealieKit
import SwiftUI

/// "128 recipes", active filter chips and a quiet sync indicator, above a grid.
struct ResultsHeader: View {
    let count: Int
    @Binding var filter: RecipeFilter

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(count == 1 ? "1 recipe" : "\(count) recipes")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                SyncBadge()
            }
            .padding(.horizontal)
            if !filter.isEmpty { ActiveFilterChips(filter: $filter) }
        }
        .padding(.bottom, 12)
    }
}

private struct ActiveFilterChips: View {
    @Binding var filter: RecipeFilter
    @Environment(RecipeStore.self) private var store

    private struct Chip: Identifiable { let id: UUID; let name: String }

    private var chips: [Chip] {
        func pick(_ all: [Organizer], _ selected: Set<UUID>) -> [Chip] {
            all.filter { selected.contains($0.id) }.map { Chip(id: $0.id, name: $0.name) }
        }
        return pick(store.categories, filter.categories) + pick(store.tags, filter.tags) + pick(store.tools, filter.tools)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(chips) { chip in
                    Button { withAnimation(.snappy) { filter.remove(chip.id) } } label: {
                        HStack(spacing: 5) {
                            Text(chip.name)
                            Image(systemName: "xmark").font(.caption2.weight(.bold))
                        }
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(Theme.accent)
                    .accessibilityLabel("Remove filter \(chip.name)")
                }
            }
            .padding(.horizontal)
        }
    }
}

struct FilterSheet: View {
    @Binding var filter: RecipeFilter
    let options: RecipeQuery.Output
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                section("Categories", options.categories, \.categories)
                section("Tags", options.tags, \.tags)
                section("Tools", options.tools, \.tools)
            }
            .overlay {
                if options.categories.isEmpty && options.tags.isEmpty && options.tools.isEmpty {
                    ContentUnavailableView("Nothing to filter by", systemImage: "line.3.horizontal.decrease",
                                           description: Text("Add categories or tags to your recipes in Mealie."))
                }
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { withAnimation { filter = RecipeFilter() } }.disabled(filter.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done", role: .confirm) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .tint(Theme.accent)
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ items: [FilterOption],
                         _ keyPath: WritableKeyPath<RecipeFilter, Set<UUID>>) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { item in
                    let selected = filter[keyPath: keyPath].contains(item.id)
                    Button {
                        if selected { filter[keyPath: keyPath].remove(item.id) } else { filter[keyPath: keyPath].insert(item.id) }
                    } label: {
                        HStack {
                            Text(item.name).foregroundStyle(.primary)
                            Spacer()
                            Text("\(item.count)").foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Theme.accent).opacity(selected ? 1 : 0)
                        }
                    }
                    .tint(.primary)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

/// Toolbar items shared by every recipe grid.
struct FilterToolbar: ToolbarContent {
    @Binding var filter: RecipeFilter
    @Binding var showFilters: Bool
    var sort: Binding<SortOption>?

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let sort {
                Menu {
                    Picker("Sort By", selection: sort) {
                        ForEach(SortOption.allCases) { Label($0.title, systemImage: $0.systemImage).tag($0) }
                    }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                    .accessibilityLabel("Sort")
            }
            Button { showFilters = true } label: {
                Image(systemName: filter.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
            }
            .accessibilityLabel(filter.isEmpty ? "Filter" : "Filter, \(filter.count) active")
        }
    }
}
