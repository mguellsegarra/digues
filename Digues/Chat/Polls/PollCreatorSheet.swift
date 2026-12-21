import SwiftUI

/// Native poll creation sheet opened when the user picks Digues Poll from the Apps tab.
struct PollCreatorSheet: View {
    let chatName: String
    let isSending: Bool
    let onSend: (PollDraft) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme
    @State private var draft = PollDraft.empty

    var body: some View {
        NavigationStack {
            PollFormContent(draft: $draft, isSending: isSending, autoFocusQuestion: true)
                .background(theme.list.blocksBackground)
                .navigationTitle("New Poll")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .disabled(isSending)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") {
                            onSend(draft)
                        }
                        .fontWeight(.semibold)
                        .disabled(!draft.canSend || isSending)
                    }
                }
        }
    }
}

extension PollDraft {
    nonisolated static var empty: PollDraft {
        PollDraft(
            question: "", options: ["", ""], isAnonymous: true,
            allowsMultipleAnswers: false, isQuiz: false, correctOptionIndex: nil, explanation: "")
    }
}

/// Reusable inset-grouped poll creation form used both in the Poll tab of `AttachmentSheet` and in `PollCreatorSheet`.
struct PollFormContent: View {
    @Binding var draft: PollDraft
    let isSending: Bool
    var autoFocusQuestion = false

    private struct OptionItem: Identifiable, Equatable {
        let id: UUID
        var text: String

        init(id: UUID = UUID(), text: String = "") {
            self.id = id
            self.text = text
        }
    }

    @Environment(\.diguesTheme) private var theme
    @State private var options: [OptionItem] = [OptionItem(), OptionItem()]
    @State private var correctOptionId: UUID?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case question
        case option(UUID)
        case explanation
    }

    private var remainingOptions: Int {
        max(0, PollSchema.maxOptions - options.count)
    }

    var body: some View {
        List {
            Section {
                TextField("Ask a question", text: $draft.question, axis: .vertical)
                    .font(DiguesFont(size: 17))
                    .foregroundStyle(theme.list.primaryText)
                    .lineLimit(1...4)
                    .focused($focusedField, equals: .question)
            } header: {
                Text("Question").diguesSectionHeaderStyle()
            }
            .listRowBackground(theme.list.blockCardBackground)

            Section {
                ForEach($options) { $item in
                    optionRow(item: $item)
                }
                .onMove { from, to in
                    options.move(fromOffsets: from, toOffset: to)
                    syncOptions()
                }

                if options.count < PollSchema.maxOptions {
                    Button {
                        let added = OptionItem()
                        options.append(added)
                        syncOptions()
                        focusedField = .option(added.id)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(theme.accent)
                            Text("Add an Option")
                                .font(DiguesFont(size: 17))
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("Poll Options").diguesSectionHeaderStyle()
            } footer: {
                if remainingOptions > 0 {
                    Text("You can add \(remainingOptions) more options.").diguesSectionFooterStyle()
                }
            }
            .listRowBackground(theme.list.blockCardBackground)

            Section {
                Toggle("Anonymous Voting", isOn: $draft.isAnonymous)
                    .font(DiguesFont(size: 17))
                    .foregroundStyle(theme.list.primaryText)
                    .tint(theme.list.switchOn)

                Toggle("Multiple Answers", isOn: $draft.allowsMultipleAnswers)
                    .font(DiguesFont(size: 17))
                    .foregroundStyle(theme.list.primaryText)
                    .tint(theme.list.switchOn)
                    .onChange(of: draft.allowsMultipleAnswers) { _, newValue in
                        if newValue { draft.isQuiz = false }
                    }

                Toggle("Quiz Mode", isOn: $draft.isQuiz)
                    .font(DiguesFont(size: 17))
                    .foregroundStyle(theme.list.primaryText)
                    .tint(theme.list.switchOn)
                    .onChange(of: draft.isQuiz) { _, newValue in
                        if newValue {
                            draft.allowsMultipleAnswers = false
                            if correctOptionId == nil {
                                correctOptionId = options.first?.id
                            }
                            syncOptions()
                        } else {
                            draft.correctOptionIndex = nil
                        }
                    }
            } header: {
                Text("Settings").diguesSectionHeaderStyle()
            }
            .listRowBackground(theme.list.blockCardBackground)

            if draft.isQuiz {
                Section {
                    TextField("Add an explanation", text: $draft.explanation, axis: .vertical)
                        .font(DiguesFont(size: 16))
                        .foregroundStyle(theme.list.primaryText)
                        .lineLimit(1...4)
                        .focused($focusedField, equals: .explanation)
                } header: {
                    Text("Explanation").diguesSectionHeaderStyle()
                }
                .listRowBackground(theme.list.blockCardBackground)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .disabled(isSending)
        .overlay {
            if isSending {
                ProgressView().controlSize(.large)
            }
        }
        .onChange(of: options) { _, _ in syncOptions() }
        .onChange(of: correctOptionId) { _, _ in syncOptions() }
        .onAppear {
            syncOptions()
            if autoFocusQuestion {
                focusedField = .question
            }
        }
    }

    private func optionRow(item: Binding<OptionItem>) -> some View {
        let itemId = item.wrappedValue.id
        let isCorrect = draft.isQuiz && correctOptionId == itemId
        return HStack(spacing: 10) {
            if draft.isQuiz {
                Button {
                    correctOptionId = itemId
                } label: {
                    Image(systemName: isCorrect ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 20))
                        .foregroundStyle(isCorrect ? Color.green : theme.list.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Mark as correct answer")
            } else if options.count > 2 {
                Button {
                    removeOption(id: itemId)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.red)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove option")
            }

            TextField("Option", text: item.text)
                .font(DiguesFont(size: 17))
                .foregroundStyle(theme.list.primaryText)
                .focused($focusedField, equals: .option(itemId))
        }
    }

    private func removeOption(id: UUID) {
        options.removeAll { $0.id == id }
        if correctOptionId == id {
            correctOptionId = options.first?.id
        }
        syncOptions()
    }

    private func syncOptions() {
        draft.options = options.map(\.text)
        if draft.isQuiz {
            let validItems = options.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            draft.correctOptionIndex =
                validItems.firstIndex(where: { $0.id == correctOptionId }) ?? (validItems.isEmpty ? nil : 0)
        } else {
            draft.correctOptionIndex = nil
        }
    }
}
