import AVFoundation
import SwiftUI
import Vision
import VisionKit

struct ScannerView: View {
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    /// nil until the camera question has been answered.
    @State private var canScan: Bool?

    var body: some View {
        NavigationStack {
            Group {
                switch canScan {
                case nil:
                    ProgressView()
                case true?:
                    CodeScanner(onCode: onCode).ignoresSafeArea()
                case false?:
                    ContentUnavailableView(
                        "Camera Unavailable", systemImage: "video.slash",
                        description: Text("Allow the camera in Settings, or go back and paste the code."))
                }
            }
            .navigationTitle("Scan Pairing Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            canScan = granted && DataScannerViewController.isSupported && DataScannerViewController.isAvailable
        }
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onCode: (String) -> Void
        private var done = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(
            _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            for item in addedItems {
                guard !done, case .barcode(let barcode) = item,
                      let text = barcode.payloadStringValue else { continue }
                done = true
                onCode(text)
            }
        }
    }
}
