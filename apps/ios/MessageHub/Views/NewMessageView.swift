import SwiftUI

/// New Message: pick people from your contacts or type numbers and emails, choose iMessage, SMS or WhatsApp (the hub
/// checks which ones reach everyone), and send the first message. If a chat with that person exists, it offers it.
struct NewMessageView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var onOpen: (String) -> Void

    struct Recipient: Hashable, Identifiable {
        var name: String
        var address: String
        var tid: String?
        var id: String { address }
    }

    @State private var query = ""
    @State private var recipients: [Recipient] = []
    @State private var matches: [ContactMatch] = []
    @State private var checks: [String: AddressCheck] = [:]
    @State private var checkErrors: [String: String] = [:]
    @State private var service = "imessage"
    @State private var text = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focus: Field?
    enum Field { case to, text }

    init(onOpen: @escaping (String) -> Void) { self.onOpen = onOpen }

    var body: some View {
        NavigationStack {
            Form {
                Section("To") {
                    ForEach(recipients) { r in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(r.name.isEmpty ? r.address : r.name)
                                if !r.name.isEmpty { Text(r.address).font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            if let e = checkErrors[r.address] {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(e)
                            } else if checks[r.address] == nil {
                                ProgressView()
                            }
                        }
                        .swipeActions { Button("Remove", role: .destructive) { remove(r) } }
                    }
                    HStack {
                        TextField("Name, number or email", text: $query)
                            .keyboardType(.default)
                            .textContentType(.name)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .focused($focus, equals: .to)
                            .onSubmit(addTyped)
                            .accessibilityIdentifier("newMessageTo")
                        if looksLikeAddress(query) {
                            Button("Add", action: addTyped)
                        }
                    }
                }
                if !matches.isEmpty && !query.isEmpty {
                    Section("Contacts") {
                        ForEach(matches) { m in
                            ForEach(m.addresses ?? [], id: \.self) { a in
                                Button { add(Recipient(name: m.name ?? "", address: a.address, tid: m.tid)) } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(m.name ?? a.address).foregroundStyle(.primary)
                                            Text(a.address).font(.footnote).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        ServiceDot(service: a.network == "whatsapp" ? "whatsapp" : "imessage")
                                    }
                                }
                            }
                        }
                    }
                }
                if let existing {
                    Section {
                        Button {
                            onOpen(existing)
                            dismiss()
                        } label: {
                            Label("Open your conversation with \(recipients.first?.name ?? "them")", systemImage: "bubble.left.and.bubble.right")
                        }
                    }
                }
                if !recipients.isEmpty {
                    Section {
                        Picker("Send with", selection: $service) {
                            ForEach(["imessage", "sms", "whatsapp"], id: \.self) { s in
                                Text(Fmt.serviceLabel(s) + (available(s) == false ? " (can't reach)" : "")).tag(s)
                            }
                        }
                        TextField("Message", text: $text, axis: .vertical)
                            .lineLimit(2...8)
                            .focused($focus, equals: .text)
                            .accessibilityIdentifier("newMessageText")
                    } footer: {
                        if available(service) == false {
                            Text("\(Fmt.serviceLabel(service)) can't reach everyone here. Choose another service.")
                        } else if recipients.count > 1 {
                            Text("This starts a group with \(recipients.count) people.")
                        }
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("New Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else {
                        Button("Send", action: send)
                            .disabled(recipients.isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || available(service) == false)
                    }
                }
            }
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 1 else { matches = []; return }
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                let found = await app.searchContacts(q)
                if query.trimmingCharacters(in: .whitespaces) == q { matches = found }
            }
            .onAppear { focus = .to }
        }
    }

    /// The one existing chat, when a single person with a chat is picked.
    private var existing: String? {
        guard recipients.count == 1 else { return nil }
        return recipients[0].tid
    }

    /// true / false when every recipient has been checked, nil while unknown.
    private func available(_ s: String) -> Bool? {
        var all = true
        for r in recipients {
            guard let c = checks[r.address] else { return nil }
            let ok: Bool? = s == "imessage" ? c.imessage : s == "sms" ? c.sms : c.whatsapp
            if ok == false { all = false }
            if ok == nil { return nil }
        }
        return all
    }

    private func looksLikeAddress(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.contains("@") || t.filter(\.isNumber).count >= 7
    }

    private func addTyped() {
        let t = query.trimmingCharacters(in: .whitespaces)
        guard looksLikeAddress(t) else { return }
        add(Recipient(name: "", address: t, tid: nil))
    }

    private func add(_ r: Recipient) {
        guard !recipients.contains(where: { $0.address == r.address }) else { query = ""; return }
        recipients.append(r)
        query = ""
        matches = []
        focus = recipients.count == 1 ? .text : .to
        Task {
            do {
                let c = try await app.checkAddress(r.address)
                checks[r.address] = c
                // The first person decides the default: iMessage when it reaches them, else WhatsApp, else SMS.
                if recipients.count == 1 {
                    service = (c.imessage ?? false) ? "imessage" : (c.whatsapp ?? false) ? "whatsapp" : (c.sms ?? false) ? "sms" : service
                }
            } catch {
                checkErrors[r.address] = error.localizedDescription
                self.error = error.localizedDescription
            }
        }
    }

    private func remove(_ r: Recipient) {
        recipients.removeAll { $0.id == r.id }
        checks[r.address] = nil
        checkErrors[r.address] = nil
    }

    private func send() {
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                let tid = try await app.compose(addresses: recipients.map(\.address), service: service, text: text)
                if !tid.isEmpty { onOpen(tid) }
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
