import UIKit
import ImageIO
import UniformTypeIdentifiers

/// The extension never connects to Muse or opens the containing app through private APIs.
final class ShareViewController: UIViewController {
    private let status = UILabel()
    private let preview = UITextView()
    private let saveButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private var draft: MuseSharedDraft?
    private var saved = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        status.text = NSLocalizedString("Preparing shared item…", comment: "")
        status.numberOfLines = 0
        status.font = .preferredFont(forTextStyle: .headline)
        preview.isEditable = false
        preview.isSelectable = true
        preview.font = .preferredFont(forTextStyle: .body)
        preview.backgroundColor = .secondarySystemBackground
        preview.layer.cornerRadius = 12
        saveButton.setTitle(NSLocalizedString("Save to Pal Again", comment: ""), for: .normal)
        saveButton.isEnabled = false
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        cancelButton.setTitle(NSLocalizedString("Cancel", comment: ""), for: .normal)
        cancelButton.addTarget(self, action: #selector(closeExtension), for: .touchUpInside)
        let controls = UIStackView(arrangedSubviews: [cancelButton, saveButton])
        controls.distribution = .fillEqually
        let stack = UIStackView(arrangedSubviews: [status, preview, controls])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -18),
            controls.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        loadSelection()
    }

    private func loadSelection() {
        let providers = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }
        guard providers.count == 1, let provider = providers.first else {
            showError(NSLocalizedString("Choose one link, text, image or file (up to 2 MB).", comment: ""))
            return
        }
        let done: (Result<MuseSharedDraft, Swift.Error>) -> Void = { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let draft):
                    self.draft = draft
                    self.preview.text = draft.text ?? "\(draft.filename ?? "") — \(ByteCountFormatter.string(fromByteCount: Int64(draft.bytes.count), countStyle: .file))"
                    self.status.text = NSLocalizedString("Nothing is sent yet. Save locally, then open Pal Again to review and send to Muse.", comment: "")
                    self.saveButton.isEnabled = true
                case .failure:
                    self.showError(NSLocalizedString("This item could not be read or is too large.", comment: ""))
                }
            }
        }

        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                done(Result {
                    guard error == nil, let url = item as? URL, url.isFileURL else { throw MuseShareInbox.Error.invalid }
                    let type = UTType(filenameExtension: url.pathExtension)
                    return try Self.readFile(url, kind: type?.conforms(to: .image) == true ? .image : .document)
                })
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, error in
                done(Result {
                    guard error == nil, let url = item as? URL else { throw MuseShareInbox.Error.invalid }
                    return try MuseSharedDraft(kind: .link, bytes: Data(url.absoluteString.utf8))
                })
            }
        } else if let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) {
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                done(Result {
                    guard error == nil, let url else { throw MuseShareInbox.Error.invalid }
                    return try Self.readFile(url, kind: .image)
                })
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, error in
                done(Result {
                    guard error == nil, let text = item as? String, text.utf8.count <= MuseSharedDraft.maxTextBytes else { throw MuseShareInbox.Error.invalid }
                    return try MuseSharedDraft(kind: .text, bytes: Data(text.utf8))
                })
            }
        } else if let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true }) {
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                done(Result {
                    guard error == nil, let url else { throw MuseShareInbox.Error.invalid }
                    return try Self.readFile(url, kind: .document)
                })
            }
        } else {
            showError(NSLocalizedString("Unsupported share item.", comment: ""))
        }
    }

    private static func readFile(_ url: URL, kind: MuseSharedDraft.Kind) throws -> MuseSharedDraft {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
            throw MuseShareInbox.Error.invalid
        }
        if kind == .image {
            // A normal iPhone photo may exceed 2 MB; downsample from the temporary file,
            // never load the full image into the memory-constrained extension.
            guard size <= 32 * 1024 * 1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = props[kCGImagePropertyPixelHeight] as? NSNumber,
                  width.doubleValue > 0, height.doubleValue > 0,
                  width.doubleValue * height.doubleValue <= 80_000_000 else { throw MuseShareInbox.Error.invalid }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw MuseShareInbox.Error.invalid
            }
            let image = UIImage(cgImage: thumbnail)
            guard let bytes = image.jpegData(compressionQuality: 0.78) else { throw MuseShareInbox.Error.invalid }
            return try MuseSharedDraft(kind: .image, bytes: bytes,
                                       filename: url.deletingPathExtension().lastPathComponent + ".jpg")
        }
        guard size <= MuseSharedDraft.maxFileBytes else { throw MuseShareInbox.Error.invalid }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: MuseSharedDraft.maxFileBytes + 1) ?? Data()
        guard bytes.count == size else { throw MuseShareInbox.Error.invalid }
        return try MuseSharedDraft(kind: kind, bytes: bytes, filename: url.lastPathComponent)
    }

    private func showError(_ text: String) {
        status.text = text
        saveButton.isEnabled = false
    }

    @objc private func save() {
        guard let draft, let inbox = MuseShareInbox.shared(), !saved else {
            showError(NSLocalizedString("Shared storage unavailable. Open Pal Again and try again.", comment: ""))
            return
        }
        do {
            try inbox.stage(draft)
            saved = true
            self.draft = nil
            preview.text = ""
            status.text = NSLocalizedString("Saved on this device. Open Pal Again to choose the chat and send.", comment: "")
            saveButton.isHidden = true
            cancelButton.setTitle(NSLocalizedString("Done", comment: ""), for: .normal)
        } catch MuseShareInbox.Error.occupied {
            showError(NSLocalizedString("A shared item is already waiting. Open Pal Again to send or discard it first.", comment: ""))
        } catch {
            showError(NSLocalizedString("Could not save the shared item.", comment: ""))
        }
    }

    @objc private func closeExtension() {
        if saved { extensionContext?.completeRequest(returningItems: [], completionHandler: nil) }
        else { extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError, userInfo: nil)) }
    }
}
