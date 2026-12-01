import SwiftUI

/// Send Later: quick times (later today 18:00, tomorrow 9:00, Monday 9:00) or any date and time. The hub sends the
/// message then, even with every app closed. Also edits a scheduled message's text and time.
struct SchedulePickerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let chat: ChatModel
    @State var text: String
    let conversationId: Int64?
    let replyTo: Int64?
    let editing: ScheduledMessage?
    var onDone: () -> Void

    @State private var when = Date().addingTimeInterval(3600)
    @State private var working = false
    @State private var error: String?

    init(chat: ChatModel, text: String, conversationId: Int64?, replyTo: Int64?, editing: ScheduledMessage?, onDone: @escaping () -> Void) {
        self.chat = chat
        _text = State(initialValue: text)
        self.conversationId = conversationId
        self.replyTo = replyTo
        self.editing = editing
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            Form {
                if editing != nil {
                    Section("Message") {
                        TextField("Message", text: $text, axis: .vertical).lineLimit(1...8)
                    }
                } else {
                    Section {
                        Text(text).lineLimit(4).foregroundStyle(.secondary)
                    }
                }
                Section("Quick times") {
                    ForEach(Fmt.quickTimes(now: Date()), id: \.self) { q in
                        Button { save(q.date) } label: {
                            HStack {
                                Text(q.label).foregroundStyle(.primary)
                                Spacer()
                                Text(q.time).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(working)
                    }
                }
                Section {
                    DatePicker("Date", selection: $when, in: Date()...Date().addingTimeInterval(365 * 86_400),
                               displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.graphical)
                    if let other = Fmt.inZone(when, zone: app.hubTimeZone) {
                        Text("That is \(other) where the hub is (\(app.hubTimeZone ?? "")).")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Pick a time")
                } footer: {
                    Text("Times are in your time zone (\(TimeZone.current.identifier)). The hub sends it, so your phone can be off.")
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(editing == nil ? "Send Later" : "Edit Scheduled Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Schedule" : "Save") { save(when) }
                        .disabled(working || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let d = editing?.sendDate { when = d }
            }
        }
    }

    private func save(_ date: Date) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                if let editing {
                    try await chat.editScheduled(editing.id, text: text, when: date)
                } else {
                    try await chat.schedule(text, conversationId: conversationId, replyTo: replyTo, when: date)
                }
                onDone()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
