import PulsHealthSync
import SwiftUI

struct StatusView: View {
    @Environment(SyncModel.self) private var model
    @State private var confirmsDisconnect = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !model.historyComplete {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Uploading your history")
                            ProgressView(value: Double(model.historyDone), total: Double(max(model.historyTotal, 1)))
                            Text("\(model.historyDone) of \(model.historyTotal) data types finished. Keep the app open and the iPhone unlocked.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Last sync") {
                        if let date = model.lastSync {
                            Text(date, format: .relative(presentation: .named))
                        } else {
                            Text("Not yet")
                        }
                    }
                    LabeledContent("Records uploaded", value: model.samplesUploaded, format: .number)
                    Button {
                        Task { await model.sync(userInitiated: true) }
                    } label: {
                        HStack {
                            Text(model.isBusy ? "Syncing…" : "Sync Now")
                            Spacer()
                            if model.isBusy { ProgressView() }
                        }
                    }
                    .disabled(model.isBusy)
                }

                if !model.failures.isEmpty {
                    Section("Problems") {
                        ForEach(model.failures) { status in
                            VStack(alignment: .leading) {
                                Text(status.descriptor.displayName)
                                Text(status.state.lastError ?? "")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    NavigationLink("Data Types") { DataTypesView() }
                    NavigationLink("Background Activity") { ActivityLogView() }
                    Button("Review Health Access") { Task { await model.requestHealthAccess() } }
                } footer: {
                    Text("iOS asks only about data it has not asked about before. To change an earlier answer, open Settings → Privacy & Security → Health.")
                }

                Section("Server") {
                    LabeledContent("Address", value: model.serverURL?.absoluteString ?? "")
                    Button(role: .destructive) {
                        confirmsDisconnect = true
                    } label: {
                        HStack {
                            Text(model.isDisconnecting ? "Disconnecting…" : "Disconnect")
                            Spacer()
                            if model.isDisconnecting { ProgressView() }
                        }
                    }
                    .disabled(model.isConnecting || model.isDisconnecting)
                }
            }
            .navigationTitle("Health Sync")
            .confirmationDialog(
                "Disconnect this server?", isPresented: $confirmsDisconnect, titleVisibility: .visible
            ) {
                Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
            } message: {
                Text("Syncing stops. Data already uploaded stays on the server.")
            }
        }
    }
}

private struct DataTypesView: View {
    @Environment(SyncModel.self) private var model

    var body: some View {
        List {
            ForEach(HealthTypeDescriptor.Group.allCases, id: \.self) { group in
                let types = model.statuses
                    .filter { $0.descriptor.group == group }
                    .sorted { $0.descriptor.displayName < $1.descriptor.displayName }
                if !types.isEmpty {
                    Section(group.rawValue) {
                        ForEach(types) { status in
                            LabeledContent(
                                status.descriptor.displayName,
                                value: status.state.totalSamplesExported, format: .number)
                        }
                    }
                }
            }
        }
        .navigationTitle("Data Types")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ActivityLogView: View {
    @Environment(SyncModel.self) private var model

    var body: some View {
        List(model.wakes) { wake in
            VStack(alignment: .leading) {
                Text(wake.trigger.displayName)
                Text(wake.startedAt, format: .dateTime.month().day().hour().minute())
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(wake.summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .overlay {
            if model.wakes.isEmpty { ContentUnavailableView("No Activity Yet", systemImage: "clock") }
        }
        .navigationTitle("Background Activity")
        .navigationBarTitleDisplayMode(.inline)
    }
}
