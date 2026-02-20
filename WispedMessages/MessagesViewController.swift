// MessagesViewController.swift
// Target Membership: WispedMessages
// v1.2 — MSMessageLiveLayout with interactive transcript bubbles, file attachments

import UIKit
import Messages
import SwiftUI
import CloudKit
import UniformTypeIdentifiers
import PhotosUI

class MessagesViewController: MSMessagesAppViewController {
    
    // MARK: - Properties
    
    private var hostingController: UIHostingController<AnyView>?
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
    }
    
    // MARK: - Conversation Updates
    
    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        configureView(for: conversation)
    }
    
    override func didSelect(_ message: MSMessage, conversation: MSConversation) {
        super.didSelect(message, conversation: conversation)
        
        // From transcript, request compact mode where "Open Wisped" button works
        if presentationStyle == .transcript {
            requestPresentationStyle(.compact)
        }
        
        configureView(for: conversation, selectedMessage: message)
    }
    
    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.didTransition(to: presentationStyle)
        if presentationStyle == .expanded {
            requestPresentationStyle(.compact)
            return
        }
        guard let conversation = activeConversation else { return }
        configureView(for: conversation)
    }
    
    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.willTransition(to: presentationStyle)
        if presentationStyle == .expanded {
            requestPresentationStyle(.compact)
        }
    }
    
    // MARK: - View Configuration
    
    private func configureView(for conversation: MSConversation, selectedMessage: MSMessage? = nil) {
        hostingController?.willMove(toParent: nil)
        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()
        
        let view: AnyView
        
        switch presentationStyle {
        case .transcript:
            view = makeTranscriptBubbleView(for: conversation)
        default:
            view = makeKeyboardView(for: conversation, selectedMessage: selectedMessage)
        }
        
        let hc = UIHostingController(rootView: view)
        hc.view.backgroundColor = .clear
        addChild(hc)
        hc.view.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(hc.view)
        
        NSLayoutConstraint.activate([
            hc.view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            hc.view.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            hc.view.topAnchor.constraint(equalTo: self.view.topAnchor),
            hc.view.bottomAnchor.constraint(equalTo: self.view.bottomAnchor)
        ])
        
        hc.didMove(toParent: self)
        hostingController = hc
    }
    
    // MARK: - Transcript Bubble View (Live Layout)
    
    private func makeTranscriptBubbleView(for conversation: MSConversation) -> AnyView {
        guard let message = conversation.selectedMessage,
              let url = message.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return AnyView(
                Text(NSLocalizedString("wisp", comment: ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
        }
        
        let params = extractMessageParams(from: components)
        let currentUser = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        let isOwnWisp = (params.createdBy == currentUser) && !currentUser.isEmpty
        
        let cachedStatus: String? = {
            guard let rn = params.recordName else { return nil }
            return WispedConstants.sharedDefaults.string(
                forKey: WispedConstants.DefaultsKey.bubbleStatusPrefix + rn
            )
        }()
        
        let effectiveAction = cachedStatus ?? params.action
        
        return AnyView(
            TranscriptBubbleView(
                taskTitle: params.title,
                status: effectiveAction,
                isOwnWisp: isOwnWisp,
                hasAttachment: params.hasAttachment,
                onAccept: { [weak self] in
                    self?.handleBubbleAccept(params: params)
                },
                onReject: { [weak self] in
                    self?.handleBubbleReject(params: params)
                },
                onOpenApp: { [weak self] in
                    self?.openMainApp()
                }
            )
        )
    }
    
    // MARK: - Keyboard Area View (Compact Mode)
    
    private func makeKeyboardView(for conversation: MSConversation, selectedMessage: MSMessage? = nil) -> AnyView {
        let isLinked = WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked)
        let currentUser = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        
        if let message = selectedMessage ?? conversation.selectedMessage,
           let url = message.url,
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            
            let params = extractMessageParams(from: components)
            let isOwnWisp = (params.createdBy == currentUser) && !currentUser.isEmpty
            
            let cachedStatus: String? = {
                guard let rn = params.recordName else { return nil }
                return WispedConstants.sharedDefaults.string(
                    forKey: WispedConstants.DefaultsKey.bubbleStatusPrefix + rn
                )
            }()
            let effectiveAction = cachedStatus ?? params.action
            
            return AnyView(
                ReceivedWispView(
                    taskTitle: params.title,
                    currentStatus: effectiveAction,
                    isOwnWisp: isOwnWisp,
                    hasAttachment: params.hasAttachment,
                    onAccept: { [weak self] in
                        self?.handleAccept(params: params, conversation: conversation)
                    },
                    onReject: { [weak self] in
                        self?.handleReject(params: params, conversation: conversation)
                    },
                    onOpenApp: { [weak self] in
                        self?.openMainApp()
                    }
                )
            )
        }
        
        if !isLinked {
            return AnyView(NotLinkedView())
        }
        
        return AnyView(
            ComposeWispView(
                onSend: { [weak self] title, attachmentURL, attachmentName in
                    self?.sendWisp(title: title, attachmentURL: attachmentURL, attachmentName: attachmentName, conversation: conversation)
                }
            )
        )
    }
    
    // MARK: - Send a Wisp (with LiveLayout)
    
    private func sendWisp(title: String, attachmentURL: URL?, attachmentName: String?, conversation: MSConversation) {
        Task {
            do {
                let attachInfo = attachmentURL != nil ? " with attachment '\(attachmentName ?? "file")'" : ""
                print("[Wisped] Extension: sending wisp '\(title)'\(attachInfo)")
                
                let task = try await TaskStore.shared.createTaskForPartner(title: title, attachmentURL: attachmentURL, attachmentName: attachmentName)
                let hasAttachment = attachmentURL != nil
                let message = composeLiveMessage(for: task, action: "created", hasAttachment: hasAttachment)
                
                try await conversation.insert(message)
                
                await MainActor.run {
                    self.dismiss()
                }
                
                print("[Wisped] Extension: wisp sent ✅ (LiveLayout)")
                
            } catch {
                print("[Wisped] Extension: Failed to create task: \(error)")
                queueOfflineTask(title: title)
            }
        }
    }
    
    // MARK: - Bubble Accept / Reject (from transcript)
    
    private func handleBubbleAccept(params: MessageParams) {
        guard let recordName = params.recordName,
              let zoneName = params.zoneName,
              let zoneOwnerName = params.zoneOwnerName else { return }
        
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        cacheBubbleStatus(recordName: recordName, status: "accepted")
        
        Task {
            do {
                try await TaskStore.shared.updateTaskStatus(
                    recordName: recordName,
                    zoneName: zoneName,
                    zoneOwnerName: zoneOwnerName,
                    newStatus: .accepted
                )
                print("[Wisped] Bubble accept ✅: \(recordName)")
            } catch {
                print("[Wisped] Bubble accept failed: \(error)")
                cacheBubbleStatus(recordName: recordName, status: nil)
            }
        }
        
        if let conversation = activeConversation {
            configureView(for: conversation)
        }
    }
    
    private func handleBubbleReject(params: MessageParams) {
        guard let recordName = params.recordName,
              let zoneName = params.zoneName,
              let zoneOwnerName = params.zoneOwnerName else { return }
        
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        cacheBubbleStatus(recordName: recordName, status: "rejected")
        
        Task {
            do {
                try await TaskStore.shared.updateTaskStatus(
                    recordName: recordName,
                    zoneName: zoneName,
                    zoneOwnerName: zoneOwnerName,
                    newStatus: .rejected
                )
                print("[Wisped] Bubble reject ✅: \(recordName)")
            } catch {
                print("[Wisped] Bubble reject failed: \(error)")
                cacheBubbleStatus(recordName: recordName, status: nil)
            }
        }
        
        if let conversation = activeConversation {
            configureView(for: conversation)
        }
    }
    
    // MARK: - Compact Mode Accept / Reject (sends reply message)
    
    private func handleAccept(params: MessageParams, conversation: MSConversation) {
        updateTaskAndReply(params: params, newStatus: .accepted, action: "accepted", conversation: conversation)
    }
    
    private func handleReject(params: MessageParams, conversation: MSConversation) {
        updateTaskAndReply(params: params, newStatus: .rejected, action: "rejected", conversation: conversation)
    }
    
    private func updateTaskAndReply(
        params: MessageParams,
        newStatus: WispedConstants.TaskStatus,
        action: String,
        conversation: MSConversation
    ) {
        guard let recordName = params.recordName,
              let zoneName = params.zoneName,
              let zoneOwnerName = params.zoneOwnerName else {
            print("[Wisped] Extension: Missing record info for status update")
            return
        }
        
        cacheBubbleStatus(recordName: recordName, status: action)
        
        Task {
            do {
                try await TaskStore.shared.updateTaskStatus(
                    recordName: recordName,
                    zoneName: zoneName,
                    zoneOwnerName: zoneOwnerName,
                    newStatus: newStatus
                )
                
                let message = composeLiveReplyMessage(
                    title: params.title,
                    recordName: recordName,
                    zoneName: zoneName,
                    zoneOwnerName: CloudKitManager.shared.actualOwnerRecordName,
                    action: action
                )
                
                try await conversation.insert(message)
                
                await MainActor.run {
                    self.dismiss()
                }
                
                print("[Wisped] Extension: task \(action) ✅")
                
            } catch {
                print("[Wisped] Extension: Failed to update task: \(error)")
            }
        }
    }
    
    // MARK: - Message Composition (LiveLayout)
    
    private func composeLiveMessage(for task: WispTask, action: String, hasAttachment: Bool = false) -> MSMessage {
        let message = MSMessage()
        
        let templateLayout = MSMessageTemplateLayout()
        templateLayout.caption = task.title
        templateLayout.subcaption = hasAttachment
            ? "📎 " + NSLocalizedString("bubble.tap_to_respond", comment: "Tap to respond")
            : NSLocalizedString("bubble.tap_to_respond", comment: "Tap to respond")
        
        let liveLayout = MSMessageLiveLayout(alternateLayout: templateLayout)
        message.layout = liveLayout
        
        let ckManager = CloudKitManager.shared
        let currentUser = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        
        var components = URLComponents()
        var queryItems = [
            URLQueryItem(name: WispedConstants.MessageKey.recordName, value: task.id),
            URLQueryItem(name: WispedConstants.MessageKey.zoneName, value: ckManager.sharedZoneID.zoneName),
            URLQueryItem(name: WispedConstants.MessageKey.zoneOwnerName, value: ckManager.actualOwnerRecordName),
            URLQueryItem(name: WispedConstants.MessageKey.taskTitle, value: task.title),
            URLQueryItem(name: WispedConstants.MessageKey.action, value: action),
            URLQueryItem(name: WispedConstants.MessageKey.createdBy, value: currentUser)
        ]
        if hasAttachment {
            queryItems.append(URLQueryItem(name: "hasAttachment", value: "true"))
        }
        components.queryItems = queryItems
        message.url = components.url
        
        return message
    }
    
    private func composeLiveReplyMessage(
        title: String,
        recordName: String,
        zoneName: String,
        zoneOwnerName: String,
        action: String
    ) -> MSMessage {
        let message = MSMessage()
        
        let templateLayout = MSMessageTemplateLayout()
        templateLayout.caption = title
        if action == "accepted" {
            templateLayout.subcaption = NSLocalizedString("bubble.accepted", comment: "Accepted ✓")
        } else {
            templateLayout.subcaption = NSLocalizedString("bubble.declined", comment: "Declined")
        }
        
        let liveLayout = MSMessageLiveLayout(alternateLayout: templateLayout)
        message.layout = liveLayout
        
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: WispedConstants.MessageKey.recordName, value: recordName),
            URLQueryItem(name: WispedConstants.MessageKey.zoneName, value: zoneName),
            URLQueryItem(name: WispedConstants.MessageKey.zoneOwnerName, value: zoneOwnerName),
            URLQueryItem(name: WispedConstants.MessageKey.taskTitle, value: title),
            URLQueryItem(name: WispedConstants.MessageKey.action, value: action)
        ]
        message.url = components.url
        
        return message
    }
    
    // MARK: - Open Main App
    
    private func openMainApp() {
        guard let url = URL(string: "\(WispedConstants.urlScheme)://open") else { return }
        self.extensionContext?.open(url) { success in
            print("[Wisped] Extension: Open main app — \(success ? "success" : "failed")")
        }
    }
    
    // MARK: - Bubble Status Cache
    
    private func cacheBubbleStatus(recordName: String, status: String?) {
        let key = WispedConstants.DefaultsKey.bubbleStatusPrefix + recordName
        if let status = status {
            WispedConstants.sharedDefaults.set(status, forKey: key)
        } else {
            WispedConstants.sharedDefaults.removeObject(forKey: key)
        }
    }
    
    // MARK: - Helpers
    
    struct MessageParams {
        var recordName: String?
        var zoneName: String?
        var zoneOwnerName: String?
        var title: String
        var action: String?
        var createdBy: String?
        var hasAttachment: Bool
    }
    
    private func extractMessageParams(from components: URLComponents) -> MessageParams {
        let items = components.queryItems ?? []
        return MessageParams(
            recordName: items.first(where: { $0.name == WispedConstants.MessageKey.recordName })?.value,
            zoneName: items.first(where: { $0.name == WispedConstants.MessageKey.zoneName })?.value,
            zoneOwnerName: items.first(where: { $0.name == WispedConstants.MessageKey.zoneOwnerName })?.value,
            title: items.first(where: { $0.name == WispedConstants.MessageKey.taskTitle })?.value ?? "Task",
            action: items.first(where: { $0.name == WispedConstants.MessageKey.action })?.value,
            createdBy: items.first(where: { $0.name == WispedConstants.MessageKey.createdBy })?.value,
            hasAttachment: items.first(where: { $0.name == "hasAttachment" })?.value == "true"
        )
    }
    
    // MARK: - Offline Queue
    
    private func queueOfflineTask(title: String) {
        var queue = WispedConstants.sharedDefaults.stringArray(
            forKey: WispedConstants.DefaultsKey.pendingOfflineTasks
        ) ?? []
        queue.append(title)
        WispedConstants.sharedDefaults.set(queue, forKey: WispedConstants.DefaultsKey.pendingOfflineTasks)
        print("[Wisped] Task queued offline: \(title)")
    }
    
    // MARK: - Transcript Presentation (LiveLayout sizing)
    
    override func contentSizeThatFits(_ size: CGSize) -> CGSize {
        return CGSize(width: size.width, height: 112)
    }
}

// MARK: - WispYellow Color

extension Color {
    static let wispYellow = Color(red: 253/255, green: 216/255, blue: 0/255) // #FDD800
}

// MARK: - File Attachment Helper

/// Copies a file into the App Group container so CKAsset can reference it.
/// For images, resizes to keep file size manageable. For other files, copies as-is.
func copyFileToAppGroup(_ sourceURL: URL) -> URL? {
    guard let containerURL = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: WispedConstants.appGroupID
    ) else { return nil }
    
    let attachDir = containerURL.appendingPathComponent("WispAttachments", isDirectory: true)
    try? FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
    
    let ext = sourceURL.pathExtension.lowercased()
    let imageExts = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp"]
    
    do {
        if imageExts.contains(ext), let imageData = try? Data(contentsOf: sourceURL),
           let uiImage = UIImage(data: imageData) {
            // Resize and compress images
            let maxDimension: CGFloat = 1600
            let resized = resizeImage(uiImage, maxDimension: maxDimension)
            if let jpegData = resized.jpegData(compressionQuality: 0.7) {
                let fileName = UUID().uuidString + ".jpg"
                let destURL = attachDir.appendingPathComponent(fileName)
                try jpegData.write(to: destURL)
                print("[Wisped] Image resized & saved: \(jpegData.count / 1024)KB → \(destURL.lastPathComponent)")
                return destURL
            }
        }
        
        // Non-image files: copy as-is (up to 50 MB CKAsset limit)
        let fileName = UUID().uuidString + "." + (ext.isEmpty ? "dat" : ext)
        let destURL = attachDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int) ?? 0
        print("[Wisped] File copied: \(fileSize / 1024)KB → \(destURL.lastPathComponent)")
        return destURL
        
    } catch {
        print("[Wisped] Failed to copy file: \(error)")
        return nil
    }
}

// MARK: - Resize Helper (free function)

private func resizeImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
    let size = image.size
    guard max(size.width, size.height) > maxDimension else { return image }
    
    let scale = maxDimension / max(size.width, size.height)
    let newSize = CGSize(width: size.width * scale, height: size.height * scale)
    
    let renderer = UIGraphicsImageRenderer(size: newSize)
    return renderer.image { _ in
        image.draw(in: CGRect(origin: .zero, size: newSize))
    }
}

// MARK: - Transcript Bubble View (rendered inside message bubbles)

struct TranscriptBubbleView: View {
    
    let taskTitle: String
    let status: String?
    let isOwnWisp: Bool
    let hasAttachment: Bool
    let onAccept: () -> Void
    let onReject: () -> Void
    let onOpenApp: () -> Void
    
    var body: some View {
        Group {
            if (status == nil || status == "created") && !isOwnWisp {
                pendingContent
            } else {
                resolvedContent
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    
    // MARK: - Pending (accept/reject pill buttons)
    
    private var pendingContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(taskTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                
                if hasAttachment {
                    Image(systemName: "paperclip")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            HStack(spacing: 8) {
                Button(action: onAccept) {
                    Label(
                        NSLocalizedString("bubble.accept_button", comment: "I'll do it"),
                        systemImage: "hand.thumbsup.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(.systemGray))
                    .cornerRadius(14)
                }
                .buttonStyle(.plain)
                
                Button(action: onReject) {
                    Text(NSLocalizedString("bubble.reject_button", comment: "Not now"))
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(.systemGray5))
                        .cornerRadius(14)
                }
                .buttonStyle(.plain)
            }
        }
    }
    
    // MARK: - Resolved (status display — tapping the bubble opens compact mode via didSelect)
    
    private var resolvedContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(taskTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                
                if hasAttachment {
                    Image(systemName: "paperclip")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            
            HStack(spacing: 4) {
                if status == "accepted" || status == "completed" {
                    Label(
                        NSLocalizedString("status.accepted", comment: "Accepted"),
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundColor(.green)
                    
                } else if status == "rejected" {
                    Label(
                        NSLocalizedString("status.declined", comment: "Declined"),
                        systemImage: "xmark.circle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundColor(.red)
                    
                } else if isOwnWisp {
                    Label(
                        NSLocalizedString("status.sent", comment: "Sent"),
                        systemImage: "paperplane.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
                }
                
                Text("·")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Link(destination: URL(string: "\(WispedConstants.urlScheme)://open")!) {
                    Text(NSLocalizedString("bubble.tap_to_open", comment: "Tap to open"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .underline()
                }
            }
        }
    }
}

// MARK: - Keyboard Area Views

struct NotLinkedView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 36))
                .foregroundColor(.secondary)
            
            Text(NSLocalizedString("extension.not_linked", comment: "Open Wisped to link with your partner first"))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ComposeWispView: View {
    
    let onSend: (String, URL?, String?) -> Void
    
    @State private var taskTitle = ""
    @State private var isSending = false
    @State private var showFilePicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var attachedFileURL: URL?      // copy in App Group container
    @State private var attachedFileName: String?   // original name
    @State private var attachedThumbnail: UIImage? // preview (images only)
    
    private var hasAttachment: Bool { attachedFileURL != nil }
    
    var body: some View {
        VStack(spacing: 0) {
            // Attachment preview
            if let fileName = attachedFileName {
                HStack {
                    if let thumbnail = attachedThumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 48, height: 48)
                            .cornerRadius(8)
                            .clipped()
                    } else {
                        Image(systemName: iconForFile(fileName))
                            .font(.title2)
                            .foregroundColor(.wispYellow)
                            .frame(width: 48, height: 48)
                    }
                    
                    Text(fileName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    
                    Spacer()
                    
                    Button {
                        removeAttachment()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.body)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 4)
            }
            
            // Compose row
            HStack(spacing: 6) {
                // Photo library picker
                PhotosPicker(
                    selection: $selectedPhotoItem,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Image(systemName: hasAttachment && attachedThumbnail != nil ? "photo.fill" : "photo")
                        .font(.title3)
                        .foregroundColor(hasAttachment && attachedThumbnail != nil ? .wispYellow : .secondary)
                }
                .buttonStyle(.plain)
                
                // File picker
                Button {
                    showFilePicker = true
                } label: {
                    Image(systemName: hasAttachment && attachedThumbnail == nil ? "paperclip.circle.fill" : "paperclip")
                        .font(.title3)
                        .foregroundColor(hasAttachment && attachedThumbnail == nil ? .wispYellow : .secondary)
                }
                .buttonStyle(.plain)
                
                TextField(NSLocalizedString("compose.placeholder", comment: "Send a wisp…"), text: $taskTitle)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.send)
                    .onSubmit { send() }
                    .tint(.wispYellow)
                
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(canSend ? .wispYellow : .gray)
                }
                .disabled(!canSend)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .fileImporter(
            isPresented: $showFilePicker,
            allowedContentTypes: [.pdf, .plainText, .spreadsheet, .presentation,
                                  UTType("com.microsoft.word.doc") ?? .data,
                                  UTType("org.openxmlformats.wordprocessingml.document") ?? .data],
            allowsMultipleSelection: false
        ) { result in
            handleFileSelection(result)
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            loadPhoto(from: newItem)
        }
    }
    
    private var canSend: Bool {
        !taskTitle.trimmingCharacters(in: .whitespaces).isEmpty && !isSending
    }
    
    private func send() {
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !isSending else { return }
        isSending = true
        onSend(title, attachedFileURL, attachedFileName)
    }
    
    private func removeAttachment() {
        if let url = attachedFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        attachedFileURL = nil
        attachedFileName = nil
        attachedThumbnail = nil
        selectedPhotoItem = nil
    }
    
    // MARK: - Photo Library handler
    
    private func loadPhoto(from item: PhotosPickerItem?) {
        guard let item = item else { return }
        
        item.loadTransferable(type: Data.self) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let data):
                    guard let data = data,
                          let uiImage = UIImage(data: data) else {
                        print("[Wisped] Failed to decode photo data")
                        return
                    }
                    
                    let resized = resizeImage(uiImage, maxDimension: 1600)
                    guard let jpegData = resized.jpegData(compressionQuality: 0.7) else { return }
                    
                    // Save to App Group as JPEG
                    let fileName = "photo_\(UUID().uuidString).jpg"
                    guard let containerURL = FileManager.default.containerURL(
                        forSecurityApplicationGroupIdentifier: WispedConstants.appGroupID
                    ) else { return }
                    
                    let attachDir = containerURL.appendingPathComponent("WispAttachments", isDirectory: true)
                    try? FileManager.default.createDirectory(at: attachDir, withIntermediateDirectories: true)
                    let destURL = attachDir.appendingPathComponent(fileName)
                    
                    do {
                        try jpegData.write(to: destURL)
                        self.attachedFileURL = destURL
                        self.attachedFileName = fileName
                        self.attachedThumbnail = resized
                        print("[Wisped] Photo loaded: \(jpegData.count / 1024)KB")
                    } catch {
                        print("[Wisped] Failed to save photo: \(error)")
                    }
                    
                case .failure(let error):
                    print("[Wisped] Photo load error: \(error)")
                }
            }
        }
    }
    
    // MARK: - File picker handler
    
    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let sourceURL = urls.first else { return }
            
            guard sourceURL.startAccessingSecurityScopedResource() else {
                print("[Wisped] Failed to access security-scoped resource")
                return
            }
            defer { sourceURL.stopAccessingSecurityScopedResource() }
            
            let originalName = sourceURL.lastPathComponent
            
            guard let copiedURL = copyFileToAppGroup(sourceURL) else {
                print("[Wisped] Failed to copy file to App Group")
                return
            }
            
            self.attachedFileURL = copiedURL
            self.attachedFileName = originalName
            self.attachedThumbnail = nil
            self.selectedPhotoItem = nil
            
            print("[Wisped] File attached: \(originalName)")
            
        case .failure(let error):
            print("[Wisped] File picker error: \(error)")
        }
    }
    
    private func iconForFile(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext"
        case "doc", "docx", "pages": return "doc.text"
        case "xls", "xlsx", "numbers": return "tablecells"
        case "txt", "rtf": return "doc.plaintext"
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp": return "photo"
        default: return "paperclip"
        }
    }
}

struct ReceivedWispView: View {
    
    let taskTitle: String
    let currentStatus: String?
    let isOwnWisp: Bool
    let hasAttachment: Bool
    let onAccept: () -> Void
    let onReject: () -> Void
    let onOpenApp: () -> Void
    
    @State private var isProcessing = false
    
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            
            HStack(spacing: 4) {
                Text(taskTitle)
                    .font(.headline)
                    .lineLimit(3)
                
                if hasAttachment {
                    Image(systemName: "paperclip")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            
            if currentStatus == "accepted" || currentStatus == "completed" {
                Label(
                    NSLocalizedString("status.accepted", comment: "Accepted"),
                    systemImage: "checkmark.seal.fill"
                )
                .font(.subheadline.weight(.medium))
                .foregroundColor(.green)
                
                openAppButton
                
            } else if currentStatus == "rejected" {
                Label(
                    NSLocalizedString("status.declined", comment: "Declined"),
                    systemImage: "hand.thumbsdown.fill"
                )
                .font(.subheadline.weight(.medium))
                .foregroundColor(.red)
                
            } else if isOwnWisp {
                Label(
                    NSLocalizedString("status.sent", comment: "Sent"),
                    systemImage: "paperplane.fill"
                )
                .font(.subheadline.weight(.medium))
                .foregroundColor(.secondary)
                
                openAppButton
                
            } else if isProcessing {
                ProgressView()
            } else {
                VStack(spacing: 8) {
                    Button {
                        isProcessing = true
                        onAccept()
                    } label: {
                        Label(
                            NSLocalizedString("bubble.accept_button", comment: "I'll do it"),
                            systemImage: "hand.thumbsup.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: 200)
                        .padding(.vertical, 10)
                        .background(Color.green.opacity(0.85))
                        .cornerRadius(20)
                    }
                    .buttonStyle(.plain)
                    
                    Button {
                        isProcessing = true
                        onReject()
                    } label: {
                        Text(NSLocalizedString("bubble.reject_button", comment: "Not now"))
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16)
    }
    
    private var openAppButton: some View {
        Link(destination: URL(string: "\(WispedConstants.urlScheme)://open")!) {
            Label(
                NSLocalizedString("action.open_app", comment: "Open Wisped"),
                systemImage: "arrow.up.forward.app"
            )
            .font(.subheadline.weight(.medium))
            .foregroundColor(.black)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.wispYellow)
            .cornerRadius(20)
        }
    }
}
