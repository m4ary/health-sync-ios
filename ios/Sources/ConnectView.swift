import SwiftUI

struct ConnectView: View {
    @Environment(SyncModel.self) private var model
    @State private var address = ""
    @State private var token = ""
    @State private var isScanning = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Scan Pairing Code", systemImage: "qrcode.viewfinder") { isScanning = true }
                    PasteButton(payloadType: String.self) { strings in
                        guard let code = strings.first else { return }
                        Task { @MainActor in await model.connect(pairingCode: code) }
                    }
                } footer: {
                    Text("Your server's setup prints the pairing code. Scanning it uploads all the Health data you allow to that server.")
                }
                Section("Or enter it yourself") {
                    TextField("https://health.example.com", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Token", text: $token)
                    Button("Connect") {
                        Task { await model.connect(address: address, token: token) }
                    }
                    .disabled(address.isEmpty || token.isEmpty)
                }
            }
            .navigationTitle("Connect Your Server")
            .disabled(model.isConnecting)
            .overlay {
                if model.isConnecting { ProgressView().controlSize(.large) }
            }
            .sheet(isPresented: $isScanning) {
                ScannerView { code in
                    isScanning = false
                    Task {
                        // Let the sheet go first: the Health sheet comes next.
                        try? await Task.sleep(for: .milliseconds(600))
                        await model.connect(pairingCode: code)
                    }
                }
            }
        }
    }
}
