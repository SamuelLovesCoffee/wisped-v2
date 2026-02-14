// TaskStore.swift
// Shared between Wisped App and Messages Extension
// Target Membership: WispedApp, WispedMessages

import Foundation
import CloudKit
import Combine

/// Observable store for all tasks in the shared list.
/// Both the main app and Messages extension use this to read/write tasks.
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
    
    /// Tasks assigned to the current user that need attention
    var myPendingTasks: [WispTask] {
        tasks.filter { $0.isAssignedToMe && $0.status == .pending }
    }
    
    /// Tasks the current user created
    var tasksICreated: [WispTask] {
        tasks.filter { $0.isCreatedByMe }
    }
    
    // MARK: - Init
    
    private init() {}
    
    // MARK: - Fetch
    
    /// Load all tasks from CloudKit
    func fetchTasks() async {
        guard WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked) else {
            tasks = []
            return
        }
        
        isLoading = true
        errorMessage = nil
        
        do {
            let records = try await CloudKitManager.shared.fetchRecords(
                ofType: WispedConstants.RecordType.task
            )
            
            self.tasks = records.compactMap { WispTask(from: $0) }
                .sorted { $0.createdAt > $1.createdAt }
            
        } catch {
            self.errorMessage = "Failed to load tasks: \(error.localizedDescription)"
            print("[Wisped] Fetch tasks error: \(error)")
        }
        
        isLoading = false
    }
    
    // MARK: - Create Task
    
    /// Create a new task in CloudKit. Called by the Messages extension when sending a Wisp.
    /// Returns the created WispTask (with its CloudKit record name as ID).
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
        
        // Update local list
        self.tasks.insert(savedTask, at: 0)
        print("[Wisped] Task created ✅: \(savedTask.id)")
        
        return savedTask
    }
    
    /// Create a task and assign to partner (convenience — determines partner automatically)
    @discardableResult
    func createTaskForPartner(title: String) async throws -> WispTask {
        // Ensure user record name is cached (needed by createTask)
        _ = try await CloudKitManager.shared.fetchCurrentUserRecordName()
        // Assign to partner = anyone who isn't the current user
        // For now, we store "partner" as the assignee; actual user identity resolved at display time
        return try await createTask(title: title, assignedTo: "partner")
    }
    
    // MARK: - Update Status
    
    /// Accept a task
    func acceptTask(_ task: WispTask) async throws {
        try await updateTaskStatus(task, newStatus: .accepted)
    }
    
    /// Reject a task
    func rejectTask(_ task: WispTask) async throws {
        try await updateTaskStatus(task, newStatus: .rejected)
    }
    
    /// Mark a task as completed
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
    }
    
    /// Update task status (generic)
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
    }
    
    // MARK: - Update Status by Record Name (for Messages Extension)
    
    /// Update a task's status by its record name — used by the Messages extension.
    /// Always uses the local sharedZoneID (which is correct for both owner and participant)
    /// rather than the zone info from the message URL (which may be stale).
    func updateTaskStatus(
        recordName: String,
        zoneName: String,
        zoneOwnerName: String,
        newStatus: WispedConstants.TaskStatus
    ) async throws {
        // Use the locally-stored zone ID which is always correct for the current user's database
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
    
    /// Tasks completed by the current user this week
    var myCompletedThisWeek: Int {
        let startOfWeek = Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        let myID = WispedConstants.sharedDefaults.string(forKey: WispedConstants.DefaultsKey.currentUserRecordName) ?? ""
        
        return tasks.filter { task in
            task.status == .completed &&
            task.completedBy == myID &&
            (task.completedAt ?? .distantPast) >= startOfWeek
        }.count
    }
    
    /// Tasks completed by the partner this week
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
