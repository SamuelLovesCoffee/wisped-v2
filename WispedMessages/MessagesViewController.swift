// MessagesViewController.swift
// Target Membership: WispedMessages

import UIKit
import Messages
import SwiftUI
import CloudKit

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
        presentView(for: conversation)
    }
    
    override func didSelect(_ message: MSMessage, conversation: MSConversation) {
        super.didSelect(message, conversation: conversation)
        presentView(for: conversation, selectedMessage: message)
    }
    
    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.didTransition(to: presentationStyle)
        
        // If we ended up expanded, snap back to compact
        if presentationStyle == .expanded {
            requestPresentationStyle(.compact)
            return
        }
        
        guard let conversation = activeConversation else { return }
        presentView(for: conversation)
    }
    
    // Intercept expansion BEFORE it happens
    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.willTransition(to: presentationStyle)
        
        if presentationStyle == .expanded {
            // Request compact immediately — this fights the auto-expand
            // Note: iOS may still briefly show expanded for keyboard input
            requestPresentationStyle(.compact)
        }
    }
    
    // MARK: - View Presentation
    
    private func presentView(for conversation: MSConversation, selectedMessage: MSMessage? = nil) {
        hostingController?.willMove(toParent: nil)
        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()
        
        let isLinked = WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked)
        let currentUser = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        
        let view: AnyView
        
        if let message = selectedMessage ?? conversation.selectedMessage,
           let url = message.url,
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            
            let params = extractMessageParams(from: components)
            
            // Check if this is the user's own wisp
            let isOwnWisp = (params.createdBy == currentUser) && !currentUser.isEmpty
            
            view = AnyView(
                ReceivedWispView(
                    taskTitle: params.title,
                    currentStatus: params.action,
                    isOwnWisp: isOwnWisp,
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
        } else if !isLinked {
            view = AnyView(NotLinkedView())
        } else {
            view = AnyView(
                ComposeWispView(
                    onSend: { [weak self] title in
                        self?.sendWisp(title: title, conversation: conversation)
                    }
                )
            )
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
    
    // MARK: - Send a Wisp
    
    private func sendWisp(title: String, conversation: MSConversation) {
        Task {
            do {
                print("[Wisped] Extension: sending wisp '\(title)'")
                
                let task = try await TaskStore.shared.createTaskForPartner(title: title)
                let message = composeMessage(for: task, action: "created")
                
                try await conversation.insert(message)
                
                await MainActor.run {
                    self.dismiss()
                }
                
                print("[Wisped] Extension: wisp sent ✅")
                
            } catch {
                print("[Wisped] Extension: Failed to create task: \(error)")
                queueOfflineTask(title: title)
            }
        }
    }
    
    // MARK: - Accept / Reject
    
    private func handleAccept(params: MessageParams, conversation: MSConversation) {
        updateTaskAndReply(
            params: params,
            newStatus: .accepted,
            action: "accepted",
            conversation: conversation
        )
    }
    
    private func handleReject(params: MessageParams, conversation: MSConversation) {
        updateTaskAndReply(
            params: params,
            newStatus: .rejected,
            action: "rejected",
            conversation: conversation
        )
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
        
        Task {
            do {
                try await TaskStore.shared.updateTaskStatus(
                    recordName: recordName,
                    zoneName: zoneName,
                    zoneOwnerName: zoneOwnerName,
                    newStatus: newStatus
                )
                
                let message = composeReplyMessage(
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
    
    // MARK: - Message Composition
    
    private func composeMessage(for task: WispTask, action: String) -> MSMessage {
        let message = MSMessage()
        let layout = MSMessageTemplateLayout()
        
        layout.caption = task.title
        layout.subcaption = "Tap to respond"
        
        message.layout = layout
        
        let ckManager = CloudKitManager.shared
        let currentUser = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: WispedConstants.MessageKey.recordName, value: task.id),
            URLQueryItem(name: WispedConstants.MessageKey.zoneName, value: ckManager.sharedZoneID.zoneName),
            URLQueryItem(name: WispedConstants.MessageKey.zoneOwnerName, value: ckManager.actualOwnerRecordName),
            URLQueryItem(name: WispedConstants.MessageKey.taskTitle, value: task.title),
            URLQueryItem(name: WispedConstants.MessageKey.action, value: action),
            URLQueryItem(name: WispedConstants.MessageKey.createdBy, value: currentUser)
        ]
        message.url = components.url
        
        return message
    }
    
    private func composeReplyMessage(
        title: String,
        recordName: String,
        zoneName: String,
        zoneOwnerName: String,
        action: String
    ) -> MSMessage {
        let message = MSMessage()
        let layout = MSMessageTemplateLayout()
        
        if action == "accepted" {
            layout.caption = title
            layout.subcaption = "Accepted ✓"
        } else {
            layout.caption = title
            layout.subcaption = "Declined"
        }
        
        message.layout = layout
        
        // Keep URL as plain query items — MSMessage URLs must not use custom schemes
        // or iOS will try to route them away from the extension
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
    
    // MARK: - Helpers
    
    struct MessageParams {
        var recordName: String?
        var zoneName: String?
        var zoneOwnerName: String?
        var title: String
        var action: String?
        var createdBy: String?
    }
    
    private func extractMessageParams(from components: URLComponents) -> MessageParams {
        let items = components.queryItems ?? []
        return MessageParams(
            recordName: items.first(where: { $0.name == WispedConstants.MessageKey.recordName })?.value,
            zoneName: items.first(where: { $0.name == WispedConstants.MessageKey.zoneName })?.value,
            zoneOwnerName: items.first(where: { $0.name == WispedConstants.MessageKey.zoneOwnerName })?.value,
            title: items.first(where: { $0.name == WispedConstants.MessageKey.taskTitle })?.value ?? "Task",
            action: items.first(where: { $0.name == WispedConstants.MessageKey.action })?.value,
            createdBy: items.first(where: { $0.name == WispedConstants.MessageKey.createdBy })?.value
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
}

// MARK: - SwiftUI Views

struct NotLinkedView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 36))
                .foregroundColor(.secondary)
            
            Text("Open Wisped to link\nwith your partner first")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Compose — always compact single-line
struct ComposeWispView: View {
    
    let onSend: (String) -> Void
    
    @State private var taskTitle = ""
    @State private var isSending = false
    
    var body: some View {
        HStack(spacing: 8) {
            TextField("Send a wisp…", text: $taskTitle)
                .textFieldStyle(.roundedBorder)
                .submitLabel(.send)
                .onSubmit { send() }
            
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundColor(canSend ? .accentColor : .gray)
            }
            .disabled(!canSend)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
    
    private var canSend: Bool {
        !taskTitle.trimmingCharacters(in: .whitespaces).isEmpty && !isSending
    }
    
    private func send() {
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !isSending else { return }
        isSending = true
        onSend(title)
    }
}

/// Received wisp — vertically centered with accept/reject or status
struct ReceivedWispView: View {
    
    let taskTitle: String
    let currentStatus: String?
    let isOwnWisp: Bool
    let onAccept: () -> Void
    let onReject: () -> Void
    let onOpenApp: () -> Void
    
    @State private var isProcessing = false
    
    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            
            // Task title
            Text(taskTitle)
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            
            // Status or action buttons
            if currentStatus == "accepted" {
                Label("Accepted", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.green)
                
                openAppButton
                
            } else if currentStatus == "rejected" {
                Label("Declined", systemImage: "hand.thumbsdown.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.red)
                
            } else if isOwnWisp {
                Label("Sent", systemImage: "paperplane.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.secondary)
                
                openAppButton
                
            } else if isProcessing {
                ProgressView()
            } else {
                HStack(spacing: 20) {
                    Button {
                        isProcessing = true
                        onReject()
                    } label: {
                        Image(systemName: "hand.thumbsdown")
                            .font(.body.weight(.medium))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.red.opacity(0.85))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    
                    Button {
                        isProcessing = true
                        onAccept()
                    } label: {
                        Image(systemName: "hand.thumbsup")
                            .font(.body.weight(.medium))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.green.opacity(0.85))
                            .clipShape(Circle())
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
        Button {
            onOpenApp()
        } label: {
            Label("Open Wisped", systemImage: "arrow.up.forward.app")
                .font(.subheadline.weight(.medium))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.accentColor)
                .cornerRadius(20)
        }
        .buttonStyle(.plain)
    }
}
