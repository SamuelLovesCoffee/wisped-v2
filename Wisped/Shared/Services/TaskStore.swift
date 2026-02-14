// TaskStore.swift
// Shared between Wisped App and Messages Extension
// Target Membership: WispedApp, WispedMessages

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
            
            // Detect partner completions and notify
            detectPartnerCompletions(newTasks: newTasks)
            
            self.tasks = newTasks
            
            // Persist known task states to survive app termination
            persistTaskStates(newTasks)
            
        } catch {
            self.errorMessage = "Failed to load tasks: \(error.localizedDescription)"
            print("[Wisped] Fetch tasks error: \(error)")
        }
        
        isLoading = false
    }
    
    // MARK: - Create Task
    
    @discardableResult
    func createTask(title: String, assignedTo: String) async throws -> WispTask {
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
            listRef: listRef
        )
        
        let record = task.toCKRecord()
        print("[Wisped] Creating task '\(title)' — zone: \(record.recordID.zoneID.zoneName), owner: \(record.recordID.zoneID.ownerName), DB: \(ckManager.isZoneOwner ? "private" : "shared")")
        
        let savedRecord = try await ckManager.saveRecord(record)
        
        guard let savedTask = WispTask(from: savedRecord) else {
            throw WispedError.invalidRecord
        }
        
        self.tasks.insert(savedTask, at: 0)
        print("[Wisped] Task created ✅: \(savedTask.id)")
        
        return savedTask
    }
    
    @discardableResult
    func createTaskForPartner(title: String) async throws -> WispTask {
        _ = try await CloudKitManager.shared.fetchCurrentUserRecordName()
        return try await createTask(title: title, assignedTo: "partner")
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
        }
        
        persistTaskStates(tasks)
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
    //
    // How it works:
    // 1. We persist each task's status in UserDefaults (survives app termination)
    // 2. On each fetch, we compare new statuses against persisted ones
    // 3. If a task was completed by the PARTNER since last fetch, we:
    //    a. Post a local notification (visible even when app is in background)
    //    b. Increment the badge count
    // 4. Badge clears when user opens the app and pulls to refresh
    
    /// Detect partner completions and deletions since our last known state.
    /// Posts local notifications and updates badge count.
    private func detectPartnerCompletions(newTasks: [WispTask]) {
        let myID = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        
        guard !myID.isEmpty else { return }
        
        // Load previously known task states from UserDefaults
        let knownStates = loadPersistedTaskStates()
        
        // Also load known task titles for deletion notifications
        let knownTitles = loadPersistedTaskTitles()
        
        var newCompletionCount = 0
        let newTaskIDs = Set(newTasks.map { $0.id })
        
        // Detect completions
        for task in newTasks {
            let previousStatus = knownStates[task.id]
            
            if task.status == .completed,
               previousStatus != WispedConstants.TaskStatus.completed.rawValue,
               task.completedBy != myID,
               task.completedBy != nil {
                
                newCompletionCount += 1
                
                postLocalNotification(
                    title: "Wisp completed ✓",
                    body: task.title
                )
                
                print("[Wisped] 🔔 Partner completed: \(task.title)")
            }
        }
        
        // Detect deletions — tasks that were known but are now missing
        for (taskID, _) in knownStates {
            if !newTaskIDs.contains(taskID) {
                let title = knownTitles[taskID] ?? "a task"
                postLocalNotification(
                    title: "Wisp removed",
                    body: "\(title) was deleted"
                )
                print("[Wisped] 🔔 Wisp deleted: \(title)")
            }
        }
        
        if newCompletionCount > 0 {
            let currentBadge = WispedConstants.sharedDefaults.integer(
                forKey: WispedConstants.DefaultsKey.badgeCount
            )
            let newBadge = currentBadge + newCompletionCount
            WispedConstants.sharedDefaults.set(newBadge, forKey: WispedConstants.DefaultsKey.badgeCount)
            updateBadge(count: newBadge)
            print("[Wisped] Badge updated: \(currentBadge) → \(newBadge)")
        }
    }
    
    /// Clear the badge — call when the user has seen the task list
    func clearBadge() {
        WispedConstants.sharedDefaults.set(0, forKey: WispedConstants.DefaultsKey.badgeCount)
        updateBadge(count: 0)
    }
    
    /// Set the app icon badge count
    private func updateBadge(count: Int) {
        UNUserNotificationCenter.current().setBadgeCount(count) { error in
            if let error = error {
                print("[Wisped] Badge update error: \(error)")
            }
        }
    }
    
    /// Post a visible local notification
    private func postLocalNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil // Deliver immediately
        )
        
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("[Wisped] Local notification error: \(error)")
            }
        }
    }
    
    // MARK: - Persist Task States (survives app termination)
    
    /// Save task statuses to UserDefaults so we can detect changes after app restart
    private func persistTaskStates(_ tasks: [WispTask]) {
        let states = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.status.rawValue) })
        WispedConstants.sharedDefaults.set(states, forKey: WispedConstants.DefaultsKey.knownTaskStates)
        
        // Also persist titles so we can show them in deletion notifications
        let titles = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0.title) })
        WispedConstants.sharedDefaults.set(titles, forKey: WispedConstants.DefaultsKey.knownTaskTitles)
    }
    
    /// Load previously known task statuses
    private func loadPersistedTaskStates() -> [String: String] {
        WispedConstants.sharedDefaults.dictionary(
            forKey: WispedConstants.DefaultsKey.knownTaskStates
        ) as? [String: String] ?? [:]
    }
    
    /// Load previously known task titles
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
        case .notLinked: return "You need to link with a partner first."
        case .invalidRecord: return "Invalid task data received."
        case .noCurrentUser: return "Could not identify current user."
        }
    }
}
