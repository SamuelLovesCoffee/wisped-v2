// MessagesViewController.swift
// Target Membership: WispedMessages

import UIKit
import Messages
import SwiftUI
import CloudKit

/// The iMessage app extension controller.
/// Handles two flows:
/// 1. Composing a new Wisp (task) to send
/// 2. Receiving a Wisp and accepting/rejecting it
class MessagesViewController: MSMessagesAppViewController {
    
    // MARK: - Properties
    
    private var hostingController: UIHostingController<AnyView>?
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
    }
    
    // MARK: - Conversation Updates
    
    /// Called when the extension becomes active or a message is selected
    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        presentView(for: conversation)
    }
    
    /// Called when a message in the transcript is selected
    override func didSelect(_ message: MSMessage, conversation: MSConversation) {
        super.didSelect(message, conversation: conversation)
        presentView(for: conversation, selectedMessage: message)
    }
    
    /// Called when the extension transitions between compact and expanded
    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.didTransition(to: presentationStyle)
        guard let conversation = activeConversation else { return }
        presentView(for: conversation)
    }
    
    // MARK: - View Presentation
    
    private func presentView(for conversation: MSConversation, selectedMessage: MSMessage? = nil) {
        // Remove existing hosted view
        hostingController?.willMove(toParent: nil)
        hostingController?.view.removeFromSuperview()
        hostingController?.removeFromParent()
        
        let isLinked = WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked)
        
        let view: AnyView
        
        if let message = selectedMessage ?? conversation.selectedMessage,
           let url = message.url,
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            // A Wisp message was tapped — show accept/reject
            let params = extractMessageParams(from: components)
            view = AnyView(
                ReceivedWispView(
                    taskTitle: params.title,
                    recordName: params.recordName,
                    zoneName: params.zoneName,
                    zoneOwnerName: params.zoneOwnerName,
                    currentStatus: params.action,
                    onAccept: { [weak self] in
                        self?.handleAccept(params: params, conversation: conversation)
                    },
                    onReject: { [weak self] in
                        self?.handleReject(params: params, conversation: conversation)
                    }
                )
            )
        } else if !isLinked {
            // Not linked — show message directing to main app
            view = AnyView(NotLinkedView())
        } else {
            // Compose new Wisp
            view = AnyView(
                ComposeWispView(
                    presentationStyle: presentationStyle,
                    onSend: { [weak self] title in
                        self?.sendWisp(title: title, conversation: conversation)
                    },
                    onExpand: { [weak self] in
                        self?.requestPresentationStyle(.expanded)
                    }
                )
            )
        }
        
        let hc = UIHostingController(rootView: view)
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
                print("[Wisped] Extension: isLinked=\(WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked)), isZoneOwner=\(CloudKitManager.shared.isZoneOwner)")
                
                // Create CloudKit task record
                let task = try await TaskStore.shared.createTaskForPartner(title: title)
                
                // Build the iMessage
                let message = composeMessage(for: task, action: "created")
                
                // Insert into conversation
                try await conversation.insert(message)
                
                // Dismiss to compact
                await MainActor.run {
                    self.requestPresentationStyle(.compact)
                }
                
                print("[Wisped] Extension: wisp sent ✅")
                
            } catch {
                print("[Wisped] Extension: Failed to create task: \(error)")
                // Fallback: queue locally for later sync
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
        
        print("[Wisped] Extension: updating task \(recordName) to \(action), zone: \(zoneName), owner: \(zoneOwnerName)")
        print("[Wisped] Extension: isZoneOwner=\(CloudKitManager.shared.isZoneOwner), localZoneOwner=\(CloudKitManager.shared.sharedZoneID.ownerName)")
        
        Task {
            do {
                try await TaskStore.shared.updateTaskStatus(
                    recordName: recordName,
                    zoneName: zoneName,
                    zoneOwnerName: zoneOwnerName,
                    newStatus: newStatus
                )
                
                // Send reply message showing updated status
                let message = composeReplyMessage(
                    title: params.title,
                    recordName: recordName,
                    zoneName: zoneName,
                    zoneOwnerName: CloudKitManager.shared.actualOwnerRecordName,
                    action: action
                )
                
                try await conversation.insert(message)
                
                await MainActor.run {
                    self.requestPresentationStyle(.compact)
                }
                
                print("[Wisped] Extension: task updated ✅")
                
            } catch {
                print("[Wisped] Extension: Failed to update task: \(error)")
            }
        }
    }
    
    // MARK: - Message Composition
    
    private func composeMessage(for task: WispTask, action: String) -> MSMessage {
        let message = MSMessage()
        let layout = MSMessageTemplateLayout()
        
        layout.caption = "📋 Wisp: \(task.title)"
        layout.subcaption = "Tap to respond"
        
        message.layout = layout
        
        // IMPORTANT: Use the ACTUAL owner record name, not __defaultOwner__
        // This ensures the receiver can correctly identify the zone in their shared database
        let ckManager = CloudKitManager.shared
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: WispedConstants.MessageKey.recordName, value: task.id),
            URLQueryItem(name: WispedConstants.MessageKey.zoneName, value: ckManager.sharedZoneID.zoneName),
            URLQueryItem(name: WispedConstants.MessageKey.zoneOwnerName, value: ckManager.actualOwnerRecordName),
            URLQueryItem(name: WispedConstants.MessageKey.taskTitle, value: task.title),
            URLQueryItem(name: WispedConstants.MessageKey.action, value: action)
        ]
        message.url = components.url
        
        print("[Wisped] Composed message — record: \(task.id), zoneOwner: \(ckManager.actualOwnerRecordName)")
        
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
        
        let emoji = action == "accepted" ? "✅" : "❌"
        layout.caption = "\(emoji) \(title)"
        layout.subcaption = action == "accepted" ? "Accepted" : "Declined"
        
        message.layout = layout
        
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
    
    // MARK: - Helpers
    
    struct MessageParams {
        var recordName: String?
        var zoneName: String?
        var zoneOwnerName: String?
        var title: String
        var action: String?
    }
    
    private func extractMessageParams(from components: URLComponents) -> MessageParams {
        let items = components.queryItems ?? []
        return MessageParams(
            recordName: items.first(where: { $0.name == WispedConstants.MessageKey.recordName })?.value,
            zoneName: items.first(where: { $0.name == WispedConstants.MessageKey.zoneName })?.value,
            zoneOwnerName: items.first(where: { $0.name == WispedConstants.MessageKey.zoneOwnerName })?.value,
            title: items.first(where: { $0.name == WispedConstants.MessageKey.taskTitle })?.value ?? "Task",
            action: items.first(where: { $0.name == WispedConstants.MessageKey.action })?.value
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

// MARK: - SwiftUI Views for Messages Extension

/// Shown when the user is not yet linked with a partner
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

/// Compose a new Wisp to send
struct ComposeWispView: View {
    
    let presentationStyle: MSMessagesAppPresentationStyle
    let onSend: (String) -> Void
    let onExpand: () -> Void
    
    @State private var taskTitle = ""
    @State private var isSending = false
    
    var body: some View {
        VStack(spacing: 12) {
            if presentationStyle == .compact {
                // Compact: simple one-line input
                HStack(spacing: 8) {
                    TextField("Send a wisp…", text: $taskTitle)
                        .textFieldStyle(.roundedBorder)
                        .onTapGesture {
                            onExpand()
                        }
                    
                    Button {
                        send()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                    }
                    .disabled(taskTitle.trimmingCharacters(in: .whitespaces).isEmpty || isSending)
                }
                .padding()
            } else {
                // Expanded: more room for input
                VStack(spacing: 16) {
                    Text("Send a Wisp")
                        .font(.headline)
                    
                    TextField("What needs doing?", text: $taskTitle, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(3)
                    
                    Button {
                        send()
                    } label: {
                        HStack {
                            if isSending {
                                ProgressView()
                                    .tint(.white)
                            }
                            Text("Send Wisp")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(taskTitle.trimmingCharacters(in: .whitespaces).isEmpty || isSending)
                }
                .padding()
            }
        }
    }
    
    private func send() {
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        isSending = true
        onSend(title)
    }
}

/// Shown when a received Wisp message is tapped in the transcript
struct ReceivedWispView: View {
    
    let taskTitle: String
    let recordName: String?
    let zoneName: String?
    let zoneOwnerName: String?
    let currentStatus: String?
    let onAccept: () -> Void
    let onReject: () -> Void
    
    var body: some View {
        VStack(spacing: 16) {
            // Task title
            Text(taskTitle)
                .font(.headline)
                .multilineTextAlignment(.center)
            
            if currentStatus == "accepted" {
                Label("Accepted", systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundColor(.green)
            } else if currentStatus == "rejected" {
                Label("Declined", systemImage: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundColor(.red)
            } else {
                // Show accept/reject buttons
                HStack(spacing: 16) {
                    Button(action: onReject) {
                        Label("Decline", systemImage: "xmark")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    
                    Button(action: onAccept) {
                        Label("Accept", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
