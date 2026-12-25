import MealieKit
import SwiftUI

/// That the recipe was cooked, and how it turned out. All of it optional.
///
/// Takes the store explicitly: it is also shown on a page of the cooking `TabView`, which may lack the environment.
struct MadeFeedback: View {
    let store: RecipeStore
    let recipeID: UUID
    @State private var editingNote = false

    var body: some View {
        let entry = store.madeEntry(for: recipeID)
        VStack(spacing: 24) {
            status(entry)
            rating
            if let entry { note(entry.note) }
        }
        .frame(maxWidth: .infinity)
        .tint(Theme.accent)
        .animation(.snappy, value: entry)
        .sheet(isPresented: $editingNote) {
            NoteSheet(text: store.madeEntry(for: recipeID)?.note ?? "") { store.setMadeNote($0, for: recipeID) }
        }
    }

    @ViewBuilder private func status(_ entry: MadeEntry?) -> some View {
        if let entry {
            // Stacked when large text leaves no room beside each other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { saved(entry).lineLimit(1); undo }
                VStack(spacing: 10) { saved(entry); undo }
            }
        } else {
            Button { store.recordMade(recipeID) } label: { buttonLabel("I made this", icon: "frying.pan") }
                .buttonStyle(.glass).buttonBorderShape(.capsule)
        }
    }

    private func saved(_ entry: MadeEntry) -> some View {
        Label {
            Text(Calendar.current.isDateInToday(entry.madeAt) ? "Saved as made today" : "Saved as made yesterday")
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
        }
        .font(.title3.weight(.semibold))
    }

    private var undo: some View {
        Button { store.undoMade(recipeID) } label: {
            Text("Undo").font(.body.weight(.semibold)).frame(minHeight: 38).padding(.horizontal, 6)
        }
        .buttonStyle(.glass).buttonBorderShape(.capsule)
    }

    /// The user's own stars, not the average shown on the recipe.
    private var rating: some View {
        let current = store.summary(for: recipeID)?.userRating.map { Int($0.rounded()) }
        return VStack(spacing: 8) {
            Text("How did it turn out?").font(Theme.headingFont).multilineTextAlignment(.center)
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { stars in
                    Button { store.setRating(stars == current ? nil : stars, for: recipeID) } label: {
                        Image(systemName: stars <= current ?? 0 ? "star.fill" : "star")
                            .font(.system(size: 38)).foregroundStyle(Theme.accent)
                            .frame(width: 56, height: 56).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rate \(stars) out of 5")
                    .accessibilityAddTraits(stars == current ? .isSelected : [])
                }
            }
        }
        .sensoryFeedback(.selection, trigger: current)
    }

    @ViewBuilder private func note(_ text: String) -> some View {
        if text.isEmpty {
            Button { editingNote = true } label: { buttonLabel("Add a note", icon: "square.and.pencil") }
                .buttonStyle(.glass).buttonBorderShape(.capsule)
        } else {
            Button { editingNote = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(text).font(.title3).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "pencil").font(.title3).foregroundStyle(Theme.accent).accessibilityHidden(true)
                }
                .padding(16).frame(minHeight: 56)
                .background(.fill.tertiary, in: .rect(cornerRadius: Theme.cardRadius))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private func buttonLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        Label(title, systemImage: icon).font(.title3.weight(.semibold)).frame(minHeight: 44).padding(.horizontal, 8)
    }
}

/// `MadeFeedback` from the recipe page, for after the meal.
struct MadeFeedbackSheet: View {
    let store: RecipeStore
    let recipeID: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                MadeFeedback(store: store, recipeID: recipeID)
                    .frame(maxWidth: 520).padding(.horizontal, 24).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
        // The default glass lets the recipe's title show through behind the stars.
        .presentationBackground(Color(.systemBackground))
    }
}

/// A sheet rather than a field in place: the cooking view's arrow and space keys are only ignored under one.
private struct NoteSheet: View {
    @State var text: String
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Less salt next time…", text: $text, axis: .vertical)
                        .lineLimit(3...10).focused($focused).accessibilityIdentifier("made-note")
                } footer: {
                    Text("Saved on the recipe's timeline in Mealie, where others can see it.")
                }
            }
            .navigationTitle("Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(text); dismiss() } }
            }
            .onAppear { focused = true }
        }
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))
    }
}
