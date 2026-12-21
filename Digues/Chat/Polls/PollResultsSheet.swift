import SwiftUI

/// Detailed breakdown of who voted for each option in a public Digues Poll.
struct PollResultsSheet: View {
    let state: PollState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.diguesTheme) private var theme

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: state.question)
                            .font(DiguesFont(size: 17, weight: .semibold))
                            .foregroundStyle(theme.list.primaryText)
                        Text("\(state.totalVoters) votes")
                            .font(DiguesFont(size: 13))
                            .foregroundStyle(theme.list.secondaryText)
                    }
                    .padding(.vertical, 2)
                }
                .listRowBackground(theme.list.blockCardBackground)

                ForEach(state.options) { option in
                    let voters = state.voters(for: option.id)
                    let pct = state.percentage(for: option.id)
                    Section {
                        if voters.isEmpty {
                            Text("No votes yet")
                                .font(DiguesFont(size: 15))
                                .foregroundStyle(theme.list.secondaryText)
                        } else {
                            ForEach(voters) { voter in
                                HStack(spacing: 10) {
                                    Text(verbatim: String(voter.name.prefix(1)).uppercased())
                                        .font(DiguesFont(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 28, height: 28)
                                        .background(theme.accent, in: Circle())
                                    Text(verbatim: voter.name)
                                        .font(DiguesFont(size: 16))
                                        .foregroundStyle(theme.list.primaryText)
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text(verbatim: option.text)
                            Spacer()
                            Text("\(pct)%")
                                .monospacedDigit()
                        }
                        .font(DiguesTypography.listSectionHeader)
                        .textCase(nil)
                    }
                    .listRowBackground(theme.list.blockCardBackground)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.list.blocksBackground)
            .navigationTitle("Poll Results")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
