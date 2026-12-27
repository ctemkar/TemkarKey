import UIKit
import Vision
import UniformTypeIdentifiers

@MainActor
final class ShareViewController: UIViewController {
    private let statusLabel = UILabel()
    private let previewLabel = UILabel()
    private let appGroupID = "group.com.local.inputmethod.TemkarKeysiOS"

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
        processSharedImage()
    }

    private func setupUI() {
        view.backgroundColor = UIColor.black.withAlphaComponent(0.35)

        let card = UIView()
        card.backgroundColor = .systemBackground
        card.layer.cornerRadius = 16
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        let titleLabel = UILabel()
        titleLabel.text = "TemkarKeys Screenshot OCR"
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.text = "Reading text from screenshot…"
        statusLabel.font = .systemFont(ofSize: 14, weight: .medium)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        previewLabel.text = ""
        previewLabel.font = .systemFont(ofSize: 13)
        previewLabel.textColor = .label
        previewLabel.numberOfLines = 4
        previewLabel.translatesAutoresizingMaskIntoConstraints = false

        let doneBtn = UIButton(type: .system)
        doneBtn.setTitle("Done", for: .normal)
        doneBtn.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        doneBtn.addTarget(self, action: #selector(dismissExtension), for: .touchUpInside)
        doneBtn.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(titleLabel)
        card.addSubview(statusLabel)
        card.addSubview(previewLabel)
        card.addSubview(doneBtn)

        NSLayoutConstraint.activate([
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),

            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            statusLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            statusLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            previewLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 10),
            previewLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            previewLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            doneBtn.topAnchor.constraint(equalTo: previewLabel.bottomAnchor, constant: 14),
            doneBtn.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            doneBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14)
        ])
    }

    private func processSharedImage() {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            finishWithError("No shared image found.")
            return
        }

        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { [weak self] data, _ in
                        let cgImage: CGImage?
                        if let img = data as? UIImage {
                            cgImage = img.cgImage
                        } else if let url = data as? URL, let raw = try? Data(contentsOf: url), let img = UIImage(data: raw) {
                            cgImage = img.cgImage
                        } else if let raw = data as? Data, let img = UIImage(data: raw) {
                            cgImage = img.cgImage
                        } else {
                            cgImage = nil
                        }
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            if let cgImage {
                                self.runOCR(on: cgImage)
                            } else {
                                self.finishWithError("Could not decode screenshot.")
                            }
                        }
                    }
                    return
                }
            }
        }
        finishWithError("No image attachment found.")
    }

    private func runOCR(on cgImage: CGImage) {
        Task.detached(priority: .userInitiated) { [weak self] in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            let supported = (try? request.supportedRecognitionLanguages()) ?? ["en-US"]
            request.recognitionLanguages = ["en-US", "th-TH", "vi-VN"].filter { supported.contains($0) }
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                let sorted = observations.sorted { $0.boundingBox.origin.y > $1.boundingBox.origin.y }
                let lines = sorted
                    .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { $0.count >= 3 }
                let recent = lines.suffix(10).joined(separator: "\n")
                await MainActor.run {
                    self?.saveExtractedText(recent)
                }
            } catch {
                let msg = error.localizedDescription
                await MainActor.run {
                    self?.finishWithError("OCR failed: \(msg)")
                }
            }
        }
    }

    private func saveExtractedText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            finishWithError("No readable text found in screenshot.")
            return
        }

        guard let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            finishWithError("Could not access shared keyboard storage.")
            return
        }
        do {
            let dir = groupURL.appendingPathComponent("Library/Application Support/TemkarKeys", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try trimmed.write(to: dir.appendingPathComponent("context.txt"), atomically: true, encoding: .utf8)
        } catch {
            finishWithError("Could not save screenshot context for the keyboard.")
            return
        }
        UIPasteboard.general.string = trimmed

        statusLabel.text = "Context captured for 5 minutes. Return to your chat — replies will use it."
        statusLabel.textColor = .systemGreen
        previewLabel.text = String(trimmed.suffix(200))

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            self?.dismissExtension()
        }
    }

    private func finishWithError(_ message: String) {
        statusLabel.text = message
        statusLabel.textColor = .systemRed
    }

    @objc private func dismissExtension() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
