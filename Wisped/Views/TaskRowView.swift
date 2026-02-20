// TaskRowView.swift
// Target Membership: WispedApp
// v1.2 — Creation timestamps, reinstate swipe, reminders, file attachment preview

import SwiftUI
import QuickLook
import UserNotifications

struct TaskRowView: View {
    
    let task: WispTask
    @EnvironmentObject var taskStore: TaskStore
    @State private var isProcessing = false
    @State private var showReminderPicker = false
    @State private var reminderDate = Date().addingTimeInterval(3600)
    @State private var hasReminder = false
    @State private var showPhotoFullscreen = false
    @State private var filePreviewURL: URL?
    
    var body: some View {
        HStack(spacing: 12) {
            // Tappable status icon — tap to complete
            Button {
                if task.status == .pending || task.status == .accepted {
                    markComplete()
                }
            } label: {
                statusIcon
            }
            .buttonStyle(.plain)
            .disabled(task.status == .completed || task.status == .rejected || isProcessing)
            
            // Task content
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(task.title)
                        .font(.body)
                        .strikethrough(task.status == .completed)
                        .foregroundColor(task.status == .completed ? .secondary : .primary)
                    
                    // Attachment indicator
                    if task.hasAttachment {
                        Image(systemName: task.attachmentIcon)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    
                    // Reminder indicator
                    if hasReminder {
                        Image(systemName: "bell.fill")
                            .font(.caption2)
                            .foregroundColor(.wispYellow)
                    }
                }
                
                HStack(spacing: 8) {
                    Label(
                        task.isCreatedByMe
                            ? NSLocalizedString("task.you_sent", comment: "You sent")
                            : NSLocalizedString("task.partner_sent", comment: "Partner sent"),
                        systemImage: task.isCreatedByMe ? "arrow.up.circle" : "arrow.down.circle"
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                    
                    Text(task.statusLabel)
                        .font(.caption2.bold())
                        .foregroundColor(statusColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(statusColor.opacity(0.12))
                        .cornerRadius(4)
                }
                
                // Attachment preview
                if task.hasAttachment {
                    if let photoURL = task.photoFileURL,
                       let uiImage = UIImage(contentsOfFile: photoURL.path) {
                        // Image thumbnail
                        Button {
                            showPhotoFullscreen = true
                        } label: {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 120, height: 80)
                                .cornerRadius(8)
                                .clipped()
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    } else if let name = task.attachmentName, let fileURL = task.attachmentFileURL {
                        // Non-image file chip — tappable to preview
                        Button {
                            filePreviewURL = prepareFileForPreview(source: fileURL, originalName: name)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: task.attachmentIcon)
                                    .font(.caption)
                                    .foregroundColor(.wispYellow)
                                Text(name)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption2)
                                    .foregroundColor(.secondary.opacity(0.6))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.secondarySystemFill))
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
                
                // Creation timestamp
                Text(relativeTimestamp(for: task.createdAt))
                    .font(.caption2)
                    .foregroundColor(.secondary.opacity(0.7))
            }
            
            Spacer()
            
            // Tappable alarm icon — opens reminder picker directly
            if !hasReminder && task.status != .completed && task.status != .rejected {
                Button {
                    showReminderPicker = true
                } label: {
                    Image(systemName: "alarm")
                        .font(.callout)
                        .foregroundColor(.secondary.opacity(0.4))
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            
            if isProcessing {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        // Long-press context menu
        .contextMenu {
            if task.status != .completed {
                Button {
                    showReminderPicker = true
                } label: {
                    Label(
                        NSLocalizedString("action.remind_me", comment: "Remind Me"),
                        systemImage: "alarm"
                    )
                }
                
                Button {
                    scheduleReminder(in: 15 * 60)
                } label: {
                    Label(
                        NSLocalizedString("reminder.15min", comment: "In 15 minutes"),
                        systemImage: "clock"
                    )
                }
                
                Button {
                    scheduleReminder(in: 60 * 60)
                } label: {
                    Label(
                        NSLocalizedString("reminder.1hour", comment: "In 1 hour"),
                        systemImage: "clock"
                    )
                }
                
                Button {
                    scheduleReminder(in: 3 * 60 * 60)
                } label: {
                    Label(
                        NSLocalizedString("reminder.3hours", comment: "In 3 hours"),
                        systemImage: "clock"
                    )
                }
                
                Button {
                    scheduleTomorrowMorningReminder()
                } label: {
                    Label(
                        NSLocalizedString("reminder.tomorrow", comment: "Tomorrow morning"),
                        systemImage: "sunrise"
                    )
                }
            }
            
            if hasReminder {
                Divider()
                Button(role: .destructive) {
                    cancelReminder()
                } label: {
                    Label(
                        NSLocalizedString("action.cancel_reminder", comment: "Cancel Reminder"),
                        systemImage: "bell.slash"
                    )
                }
            }
            
            Divider()
            
            if task.status == .pending || task.status == .accepted {
                Button {
                    markComplete()
                } label: {
                    Label(
                        NSLocalizedString("action.done", comment: "Done"),
                        systemImage: "checkmark.circle"
                    )
                }
            }
            
            if task.status == .completed {
                Button {
                    reinstateTask()
                } label: {
                    Label(
                        NSLocalizedString("action.reinstate", comment: "Undo"),
                        systemImage: "arrow.uturn.backward"
                    )
                }
            }
            
            Button(role: .destructive) {
                deleteTask()
            } label: {
                Label(
                    NSLocalizedString("action.delete", comment: "Delete"),
                    systemImage: "trash"
                )
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteTask()
            } label: {
                Label(
                    NSLocalizedString("action.delete", comment: "Delete"),
                    systemImage: "trash"
                )
            }
            
            if task.status == .accepted || task.status == .pending {
                Button {
                    markComplete()
                } label: {
                    Label(
                        NSLocalizedString("action.done", comment: "Done"),
                        systemImage: "checkmark"
                    )
                }
                .tint(.green)
            }
            
            if task.status == .completed {
                Button {
                    reinstateTask()
                } label: {
                    Label(
                        NSLocalizedString("action.reinstate", comment: "Undo"),
                        systemImage: "arrow.uturn.backward"
                    )
                }
                .tint(.orange)
            }
        }
        .swipeActions(edge: .leading) {
            if task.status == .pending && task.isAssignedToMe {
                Button {
                    acceptTask()
                } label: {
                    Label(
                        NSLocalizedString("action.accept", comment: "Accept"),
                        systemImage: "hand.thumbsup"
                    )
                }
                .tint(.blue)
                
                Button {
                    rejectTask()
                } label: {
                    Label(
                        NSLocalizedString("action.decline", comment: "Decline"),
                        systemImage: "hand.thumbsdown"
                    )
                }
                .tint(.orange)
            }
        }
        .sheet(isPresented: $showReminderPicker) {
            ReminderPickerSheet(
                taskTitle: task.title,
                reminderDate: $reminderDate,
                onSchedule: {
                    scheduleReminder(at: reminderDate)
                    showReminderPicker = false
                },
                onCancel: {
                    showReminderPicker = false
                }
            )
            .presentationDetents([.height(320)])
        }
        .fullScreenCover(isPresented: $showPhotoFullscreen) {
            PhotoFullscreenView(
                photoURL: task.photoFileURL,
                taskTitle: task.title,
                onDismiss: { showPhotoFullscreen = false }
            )
        }
        .quickLookPreview($filePreviewURL)
        .onAppear {
            checkExistingReminder()
        }
    }
    
    // MARK: - File Preview Helper
    
    /// Copies the CloudKit-cached file to temp with its original name so QuickLook
    /// can determine the correct previewer from the file extension.
    private func prepareFileForPreview(source: URL, originalName: String) -> URL {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("WispPreview", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        let destURL = tempDir.appendingPathComponent(originalName)
        
        // Remove stale copy if exists
        try? FileManager.default.removeItem(at: destURL)
        
        do {
            try FileManager.default.copyItem(at: source, to: destURL)
        } catch {
            print("[Wisped] Failed to prepare file for preview: \(error)")
            return source // fall back to original URL
        }
        
        return destURL
    }
    
    // MARK: - Status Icon
    
    @ViewBuilder
    private var statusIcon: some View {
        Group {
            switch task.status {
            case .pending:
                Image(systemName: "circle")
                    .foregroundColor(.orange)
            case .accepted:
                Image(systemName: "circle")
                    .foregroundColor(.blue)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
            case .rejected:
                Image(systemName: "minus.circle")
                    .foregroundColor(.secondary)
            }
        }
        .font(.title3)
        .contentTransition(.symbolEffect(.replace))
        .animation(.easeInOut(duration: 0.3), value: task.status)
    }
    
    private var statusColor: Color {
        switch task.status {
        case .pending: return .orange
        case .accepted: return .blue
        case .completed: return .green
        case .rejected: return .secondary
        }
    }
    
    // MARK: - Relative Timestamp
    
    private func relativeTimestamp(for date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
    
    // MARK: - Reminder Scheduling
    
    private var reminderID: String {
        "wisped_reminder_\(task.id)"
    }
    
    private func scheduleReminder(in seconds: TimeInterval) {
        let date = Date().addingTimeInterval(seconds)
        scheduleReminder(at: date)
    }
    
    private func scheduleTomorrowMorningReminder() {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.day! += 1
        components.hour = 9
        components.minute = 0
        if let date = Calendar.current.date(from: components) {
            scheduleReminder(at: date)
        }
    }
    
    private func scheduleReminder(at date: Date) {
        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("notification.reminder", comment: "Wisp Reminder")
        content.body = task.title
        content.sound = .default
        
        let triggerDate = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: date
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerDate, repeats: false)
        
        let request = UNNotificationRequest(
            identifier: reminderID,
            content: content,
            trigger: trigger
        )
        
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("[Wisped] Reminder scheduling error: \(error)")
            } else {
                print("[Wisped] ⏰ Reminder set for \(date): \(task.title)")
                DispatchQueue.main.async {
                    hasReminder = true
                }
            }
        }
    }
    
    private func cancelReminder() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [reminderID]
        )
        hasReminder = false
        print("[Wisped] Reminder cancelled: \(task.title)")
    }
    
    private func checkExistingReminder() {
        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            let exists = requests.contains { $0.identifier == reminderID }
            DispatchQueue.main.async {
                hasReminder = exists
            }
        }
    }
    
    // MARK: - Task Actions
    
    private func acceptTask() {
        isProcessing = true
        Task {
            do {
                try await taskStore.acceptTask(task)
            } catch {
                taskStore.errorMessage = "Failed to accept: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
    
    private func rejectTask() {
        isProcessing = true
        Task {
            do {
                try await taskStore.rejectTask(task)
            } catch {
                taskStore.errorMessage = "Failed to decline: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
    
    private func markComplete() {
        isProcessing = true
        cancelReminder()
        Task {
            do {
                try await taskStore.completeTask(task)
            } catch {
                taskStore.errorMessage = "Failed to complete: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
    
    private func deleteTask() {
        isProcessing = true
        cancelReminder()
        Task {
            do {
                try await taskStore.deleteTask(task)
            } catch {
                taskStore.errorMessage = "Failed to delete: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
    
    private func reinstateTask() {
        isProcessing = true
        Task {
            do {
                try await taskStore.reinstateTask(task)
            } catch {
                taskStore.errorMessage = "Failed to reinstate: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
}

// MARK: - Reminder Picker Sheet

struct ReminderPickerSheet: View {
    
    let taskTitle: String
    @Binding var reminderDate: Date
    let onSchedule: () -> Void
    let onCancel: () -> Void
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(taskTitle)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
                
                DatePicker(
                    NSLocalizedString("reminder.when", comment: "When"),
                    selection: $reminderDate,
                    in: Date()...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
                .padding(.horizontal)
                
                Spacer()
                
                Button(action: onSchedule) {
                    HStack {
                        Image(systemName: "alarm")
                        Text(NSLocalizedString("action.set_reminder", comment: "Set Reminder"))
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.wispYellow)
                .foregroundColor(.black)
                .padding(.horizontal)
                .padding(.bottom)
            }
            .navigationTitle(NSLocalizedString("reminder.title", comment: "Reminder"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(NSLocalizedString("action.cancel", comment: "Cancel")) {
                        onCancel()
                    }
                }
            }
        }
    }
}

// MARK: - Photo Fullscreen Viewer

struct PhotoFullscreenView: View {
    
    let photoURL: URL?
    let taskTitle: String
    let onDismiss: () -> Void
    
    @State private var scale: CGFloat = 1.0
    
    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                
                if let url = photoURL,
                   let uiImage = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .gesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    scale = value.magnification
                                }
                                .onEnded { _ in
                                    withAnimation {
                                        scale = max(1.0, min(scale, 3.0))
                                    }
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation {
                                scale = scale > 1.0 ? 1.0 : 2.0
                            }
                        }
                } else {
                    VStack {
                        Image(systemName: "photo")
                            .font(.largeTitle)
                            .foregroundColor(.gray)
                        Text("Photo unavailable")
                            .foregroundColor(.gray)
                    }
                }
            }
            .navigationTitle(taskTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                
                // Share button
                if let url = photoURL,
                   let uiImage = UIImage(contentsOfFile: url.path) {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(
                            item: Image(uiImage: uiImage),
                            preview: SharePreview(taskTitle, image: Image(uiImage: uiImage))
                        ) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.body)
                                .foregroundColor(.white.opacity(0.7))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - WispYellow (also defined in MessagesViewController for extension target)

extension Color {
    static let wispYellow = Color(red: 253/255, green: 216/255, blue: 0/255) // #FDD800
}
