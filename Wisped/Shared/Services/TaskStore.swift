// TaskStore.swift
// Shared between Wisped App and Messages Extension
// Target Membership: WispedApp, WispedMessages
// v1.2 — Reinstate, undo toast, accept/reject/complete notifications, file attachments

import Foundation
import CloudKit
import Combine
import UserNotifications
import UIKit

@MainActor
final class TaskStore: ObservableObject {
    
    static let shared = TaskStore()
    
    // MARK: - Published
    
    @Published var tasks: [WispTask] = []
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    
    // Undo support
    @Published var lastCompletedTask: WispTask?
    @Published var showUndoToast: Bool = false
    
    // MARK: - Computed
    
    var pendingTasks: [WispTask] {
        tasks.filter { $0.status == .pending }
    }
    
    var acceptedTasks: [WispTask] {
        tasks.filter { $0.status == .accepted }
    }
    
    var completedTasks: [WispTask] {
        tasks.filter { $0.status == .completed }
    }
    
    var rejectedTasks: [WispTask] {
        tasks.filter { $0.status == .rejected }
    }
    
    var myPendingTasks: [WispTask] {
        tasks.filter { $0.isAssignedToMe && $0.status == .pending }
    }
    
    var tasksICreated: [WispTask] {
        tasks.filter { $0.isCreatedByMe }
    }
    
    // MARK: - Init
    
    private init() {}
    
    // MARK: - Fetch
    
    func fetchTasks() async {
        guard WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked) else {
            tasks = []
            updateBadge(count: 0)
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        do {
            let records = try await CloudKitManager.shared.fetchRecords(
                ofType: WispedConstants.RecordType.task
            )
            
            let newTasks = records.compactMap { WispTask(from: $0) }
                .sorted { $0.createdAt > $1.createdAt }
            
            detectPartnerChanges(newTasks: newTasks)
            self.tasks = newTasks
            persistTaskStates(newTasks)
            
        } catch {
            self.errorMessage = "Failed to load tasks: \(error.localizedDescription)"
            print("[Wisped] Fetch tasks error: \(error)")
        }
        
        isLoading = false
    }
    
    // MARK: - Create Task
    
    @discardableResult
    func createTask(title: String, assignedTo: String, attachmentURL: URL? = nil, attachmentName: String? = nil) async throws -> WispTask {
        let ckManager = CloudKitManager.shared
        let currentUser = try await ckManager.fetchCurrentUserRecordName()
        
        guard let listRef = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.sharedListRecordName
        ) else {
            throw WispedError.notLinked
        }
        
        let task = WispTask(
            title: title,
            createdBy: currentUser,
            assignedTo: assignedTo,
            listRef: listRef,
            attachmentFileURL: attachmentURL,
            attachmentName: attachmentName
        )
        
        let record = task.toCKRecord()
        let attachInfo = attachmentURL != nil ? " with attachment '\(attachmentName ?? "file")'" : ""
        print("[Wisped] Creating task '\(title)'\(attachInfo) — zone: \(record.recordID.zoneID.zoneName), owner: \(record.recordID.zoneID.ownerName), DB: \(ckManager.isZoneOwner ? "private" : "shared")")
        
        let savedRecord = try await ckManager.saveRecord(record)
        
        guard let savedTask = WispTask(from: savedRecord) else {
            throw WispedError.invalidRecord
        }
        
        self.tasks.insert(savedTask, at: 0)
        print("[Wisped] Task created ✅: \(savedTask.id)\(savedTask.hasAttachment ? " (with attachment)" : "")")
        
        return savedTask
    }
    
    @discardableResult
    func createTaskForPartner(title: String, attachmentURL: URL? = nil, attachmentName: String? = nil) async throws -> WispTask {
        _ = try await CloudKitManager.shared.fetchCurrentUserRecordName()
        return try await createTask(title: title, assignedTo: "partner", attachmentURL: attachmentURL, attachmentName: attachmentName)
    }
    
    // MARK: - Update Status
    
    func acceptTask(_ task: WispTask) async throws {
        try await updateTaskStatus(task, newStatus: .accepted)
    }
    
    func rejectTask(_ task: WispTask) async throws {
        try await updateTaskStatus(task, newStatus: .rejected)
    }
    
    func completeTask(_ task: WispTask) async throws {
        let currentUser = try await CloudKitManager.shared.fetchCurrentUserRecordName()
        
        let fields: [String: CKRecordValue?] = [
            WispedConstants.TaskField.status: WispedConstants.TaskStatus.completed.rawValue as CKRecordValue,
            WispedConstants.TaskField.updatedAt: Date() as CKRecordValue,
            WispedConstants.TaskField.completedBy: currentUser as CKRecordValue,
            WispedConstants.TaskField.completedAt: Date() as CKRecordValue
        ]
        
        let updatedRecord = try await CloudKitManager.shared.updateRecord(
            recordID: task.recordID,
            fields: fields
        )
        
        if let updatedTask = WispTask(from: updatedRecord),
           let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = updatedTask
            
            lastCompletedTask = task
            showUndoToast = true
            
            Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                await MainActor.run {
                    if self.lastCompletedTask?.id == task.id {
                        self.showUndoToast = false
                        self.lastCompletedTask = nil
                    }
                }
            }
        }
        
        persistTaskStates(tasks)
    }
    
    // MARK: - Reinstate Task (undo completion)
    
    func reinstateTask(_ task: WispTask) async throws {
        let fields: [String: CKRecordValue?] = [
            WispedConstants.TaskField.status: WispedConstants.TaskStatus.accepted.rawValue as CKRecordValue,
            WispedConstants.TaskField.updatedAt: Date() as CKRecordValue,
            WispedConstants.TaskField.completedBy: nil,
            WispedConstants.TaskField.completedAt: nil
        ]
        
        let updatedRecord = try await CloudKitManager.shared.updateRecord(
            recordID: task.recordID,
            fields: fields
        )
        
        if let updatedTask = WispTask(from: updatedRecord),
           let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = updatedTask
        }
        
        showUndoToast = false
        lastCompletedTask = nil
        
        persistTaskStates(tasks)
        print("[Wisped] Task reinstated ✅: \(task.title)")
    }
    
    private func updateTaskStatus(_ task: WispTask, newStatus: WispedConstants.TaskStatus) async throws {
        let fields: [String: CKRecordValue?] = [
            WispedConstants.TaskField.status: newStatus.rawValue as CKRecordValue,
            WispedConstants.TaskField.updatedAt: Date() as CKRecordValue
        ]
        
        let updatedRecord = try await CloudKitManager.shared.updateRecord(
            recordID: task.recordID,
            fields: fields
        )
        
        if let updatedTask = WispTask(from: updatedRecord),
           let index = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[index] = updatedTask
        }
        
        persistTaskStates(tasks)
    }
    
    // MARK: - Delete Task
    
    func deleteTask(_ task: WispTask) async throws {
        try await CloudKitManager.shared.deleteRecord(recordID: task.recordID)
        tasks.removeAll { $0.id == task.id }
        persistTaskStates(tasks)
    }
    
    // MARK: - Update Status by Record Name (Messages Extension)
    
    func updateTaskStatus(
        recordName: String,
        zoneName: String,
        zoneOwnerName: String,
        newStatus: WispedConstants.TaskStatus
    ) async throws {
        let zoneID = CloudKitManager.shared.sharedZoneID
        let recordID = CKRecord.ID(recordName: recordName, zoneID: zoneID)
        
        print("[Wisped] Updating task \(recordName) to \(newStatus.rawValue) — zone: \(zoneID.zoneName), owner: \(zoneID.ownerName)")
        
        let fields: [String: CKRecordValue?] = [
            WispedConstants.TaskField.status: newStatus.rawValue as CKRecordValue,
            WispedConstants.TaskField.updatedAt: Date() as CKRecordValue
        ]
        
        _ = try await CloudKitManager.shared.updateRecord(
            recordID: recordID,
            fields: fields
        )
    }
    
    // MARK: - Balance Stats
    
    var myCompletedThisWeek: Int {
        let startOfWeek = Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let myID = WispedConstants.sharedDefaults.string(forKey: WispedConstants.DefaultsKey.currentUserRecordName) ?? ""
        
        return tasks.filter { task in
            task.status == .completed &&
            task.completedBy == myID &&
            (task.completedAt ?? .distantPast) >= startOfWeek
        }.count
    }
    
    var partnerCompletedThisWeek: Int {
        let startOfWeek = Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let myID = WispedConstants.sharedDefaults.string(forKey: WispedConstants.DefaultsKey.currentUserRecordName) ?? ""
        
        return tasks.filter { task in
            task.status == .completed &&
            task.completedBy != myID &&
            task.completedBy != nil &&
            (task.completedAt ?? .distantPast) >= startOfWeek
        }.count
    }
    
    // MARK: - Notification & Badge System
    
    private func detectPartnerChanges(newTasks: [WispTask]) {
        let myID = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        
        guard !myID.isEmpty else { return }
        
        let knownStates = loadPersistedTaskStates()
        let knownTitles = loadPersistedTaskTitles()
        
        var badgeIncrement = 0
        let newTaskIDs = Set(newTasks.map { $0.id })
        
        for task in newTasks {
            let previousStatus = knownStates[task.id]
            
            guard let previousStatus = previousStatus else { continue }
            guard previousStatus != task.status.rawValue else { continue }
            
            if task.status == .accepted,
               previousStatus == WispedConstants.TaskStatus.pending.rawValue,
               task.createdBy == myID {
                
                let title = localizedOrFallback("notification.wisp_accepted", fallback: "Wisp accepted ✓")
                postLocalNotification(title: title, body: task.title)
                badgeIncrement += 1
                print("[Wisped] 🔔 Partner accepted: \(task.title)")
            }
            
            if task.status == .rejected,
               previousStatus == WispedConstants.TaskStatus.pending.rawValue,
               task.createdBy == myID {
                
                let title = localizedOrFallback("notification.wisp_rejected", fallback: "Wisp declined")
                postLocalNotification(title: title, body: task.title)
                badgeIncrement += 1
                print("[Wisped] 🔔 Partner rejected: \(task.title)")
            }
            
            if task.status == .completed,
               previousStatus != WispedConstants.TaskStatus.completed.rawValue,
               task.completedBy != myID,
               task.completedBy != nil {
                
                let title = localizedOrFallback("notification.wisp_completed", fallback: "Wisp completed ✓")
                postLocalNotification(title: title, body: task.title)
                badgeIncrement += 1
                print("[Wisped] 🔔 Partner completed: \(task.title)")
            }
        }
        
        for (taskID, _) in knownStates {
            if !newTaskIDs.contains(taskID) {
                let taskTitle = knownTitles[taskID] ?? "a task"
                let title = localizedOrFallback("notification.wisp_removed", fallback: "Wisp removed")
                postLocalNotification(title: title, body: "\(taskTitle) was deleted")
                print("[Wisped] 🔔 Wisp deleted: \(taskTitle)")
            }
        }
        
        if badgeIncrement > 0 {
            let currentBadge = WispedConstants.sharedDefaults.integer(
                forKey: WispedConstants.DefaultsKey.badgeCount
            )
            let newBadge = currentBadge + badgeIncrement
            WispedConstants.sharedDefaults.set(newBadge, forKey: WispedConstants.DefaultsKey.badgeCount)
            updateBadge(count: newBadge)
            print("[Wisped] Badge updated: \(currentBadge) → \(newBadge)")
        }
    }
    
    func clearBadge() {
        WispedConstants.sharedDefaults.set(0, forKey: WispedConstants.DefaultsKey.badgeCount)
        updateBadge(count: 0)
    }
    
    private func updateBadge(count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(count) { error in
            if let error = error {
                print("[Wisped] Badge update error: \(error)")
            }
        }
    }
    
    private func localizedOrFallback(_ key: String, fallback: String) -> String {
        let localized = NSLocalizedString(key, comment: "")
        return (localized == key) ? fallback : localized
    }
    
    private func postLocalNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("[Wisped] Local notification error: \(error)")
            }
        }
    }
    
    // MARK: - Persist Task States
    
    private func persistTaskStates(_ tasks: [WispTask]) {
        let states = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.status.rawValue) })
        WispedConstants.sharedDefaults.set(states, forKey: WispedConstants.DefaultsKey.knownTaskStates)
        
        let titles = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.title) })
        WispedConstants.sharedDefaults.set(titles, forKey: WispedConstants.DefaultsKey.knownTaskTitles)
    }
    
    private func loadPersistedTaskStates() -> [String: String] {
        WispedConstants.sharedDefaults.dictionary(
            forKey: WispedConstants.DefaultsKey.knownTaskStates
        ) as? [String: String] ?? [:]
    }
    
    private func loadPersistedTaskTitles() -> [String: String] {
        WispedConstants.sharedDefaults.dictionary(
            forKey: WispedConstants.DefaultsKey.knownTaskTitles
        ) as? [String: String] ?? [:]
    }
}

// MARK: - Errors

enum WispedError: LocalizedError {
    case notLinked
    case invalidRecord
    case noCurrentUser
    
    var errorDescription: String? {
        switch self {
        case .notLinked: return NSLocalizedString("error.not_linked", comment: "You need to link with a partner first.")
        case .invalidRecord: return NSLocalizedString("error.invalid_record", comment: "Invalid task data received.")
        case .noCurrentUser: return NSLocalizedString("error.no_user", comment: "Could not identify current user.")
        }
    }
}
