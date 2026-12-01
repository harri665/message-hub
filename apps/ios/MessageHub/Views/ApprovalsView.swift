import SwiftUI

/// Messages Claude asked to send through the hub's connector. Nothing goes out until Send here; Don't Send drops it.
/// A request the hub could not send stays listed with its error until dismissed.
struct ApprovalsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if app.approvalRows.isEmpty {
                    Text("No messages are waiting.").foregroundStyle(.secondary)
                }
                ForEach(app.approvalRows) { r in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(r.title).font(.headline)
                            Spacer()
                            Text(r.when).font(.footnote).foregroundStyle(.secondary)
                        }
                        Text([r.service, r.requestedBy.isEmpty ? "" : "asked by " + r.requestedBy].filter { !$0.isEmpty }
                            .joined(separator: " \u{00B7} "))
                            .font(.caption).foregroundStyle(.secondary)
                        if !r.replyText.isEmpty {
                            Text(r.replyText).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        }
                        Text(r.text)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color(uiColor: .secondarySystemFill)))
                        if !r.error.isEmpty {
                            Text(r.error).font(.footnote).foregroundStyle(.red)
                        }
                        HStack {
                            if r.busy {
                                ProgressView()
                            } else if r.failed {
                                Button("Dismiss") { app.reject(r.id) }.buttonStyle(.bordered)
                            } else {
                                Button("Don't Send", role: .destructive) { app.reject(r.id) }.buttonStyle(.bordered)
                                Spacer()
                                Button("Send") { app.approve(r.id) }.buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("approve-\(r.id)")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle(app.approvalCount == 1 ? "Claude wants to send" : "Claude's send requests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .refreshable { app.refreshApprovals() }
        }
    }
}
