// WispTask.swift
// Shared between Wisped App and Messages Extension
// Target Membership: WispedApp, WispedMessages

import Foundation
import CloudKit

/// Represents a single task ("Wisp") in the shared list.
/// Backed by a CloudKit `Task` record in the shared zone.
struct WispTask: Identifiable, Equatable {
    
    // MARK: - Properties
    
    /// Unique identifier — maps to the CKRecord.ID.recordName
    let id: String
    
    /// The task description (e.g., "Fix the closet door")
    var title: String
    
    /// Current status of the task
    var status: WispedConstants.TaskStatus
    
    /// CloudKit record name of the user who created this task
    var createdBy: String
    
    /// CloudKit record name of the user this task is assigned to
    var assignedTo: String
    
    /// Reference to the parent SharedList record name
    var listRef: String
    
    /// When the task was created
    var createdAt: Date
    
    /// When the task was last modified
    var updatedAt: Date
    
    /// CloudKit record name of the user who completed this task (nil if not completed)
    var completedBy: String?
    
    /// When the task was completed (nil if not completed)
    var completedAt: Date?
    
    // MARK: - CloudKit Conversion
    
    /// The CKRecord.ID for this task, scoped to the shared zone
    var recordID: CKRecord.ID {
        let zoneID = CloudKitManager.shared.sharedZoneID
        return CKRecord.ID(recordName: id, zoneID: zoneID)
    }
    
    /// Initialize from a CloudKit record
    init?(from record: CKRecord) {
        guard record.recordType == WispedConstants.RecordType.task,
              let title = record[WispedConstants.TaskField.title] as? String,
              let statusRaw = record[WispedConstants.TaskField.status] as? String,
              let status = WispedConstants.TaskStatus(rawValue: statusRaw),
              let createdBy = record[WispedConstants.TaskField.createdBy] as? String,
              let assignedTo = record[WispedConstants.TaskField.assignedTo] as? String,
              let listRef = record[WispedConstants.TaskField.listRef] as? String
        else {
            return nil
        }
        
        self.id = record.recordID.recordName
        self.title = title
        self.status = status
        self.createdBy = createdBy
        self.assignedTo = assignedTo
        self.listRef = listRef
        self.createdAt = record[WispedConstants.TaskField.createdAt] as? Date ?? record.creationDate ?? Date()
        self.updatedAt = record[WispedConstants.TaskField.updatedAt] as? Date ?? record.modificationDate ?? Date()
        self.completedBy = record[WispedConstants.TaskField.completedBy] as? String
        self.completedAt = record[WispedConstants.TaskField.completedAt] as? Date
    }
    
    /// Create a new WispTask locally before saving to CloudKit
    init(
        id: String = UUID().uuidString,
        title: String,
        createdBy: String,
        assignedTo: String,
        listRef: String
    ) {
        self.id = id
        self.title = title
        self.status = .pending
        self.createdBy = createdBy
        self.assignedTo = assignedTo
        self.listRef = listRef
        self.createdAt = Date()
        self.updatedAt = Date()
        self.completedBy = nil
        self.completedAt = nil
    }
    
    /// Convert to a CKRecord for saving to CloudKit.
    /// Sets the SharedList as the parent record — this is CRITICAL for CloudKit sharing.
    /// Participants can only create records that are children of the shared root record.
    func toCKRecord() -> CKRecord {
        let record = CKRecord(recordType: WispedConstants.RecordType.task, recordID: recordID)
        record[WispedConstants.TaskField.title] = title
        record[WispedConstants.TaskField.status] = status.rawValue
        record[WispedConstants.TaskField.createdBy] = createdBy
        record[WispedConstants.TaskField.assignedTo] = assignedTo
        record[WispedConstants.TaskField.listRef] = listRef
        record[WispedConstants.TaskField.createdAt] = createdAt
        record[WispedConstants.TaskField.updatedAt] = updatedAt
        record[WispedConstants.TaskField.completedBy] = completedBy
        record[WispedConstants.TaskField.completedAt] = completedAt
        
        // Set parent reference to the SharedList record.
        // In CloudKit record-based sharing, new records MUST be children of the
        // shared root record for participants to have permission to create them.
        if let listRecordName = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.sharedListRecordName
        ) {
            let listRecordID = CKRecord.ID(
                recordName: listRecordName,
                zoneID: CloudKitManager.shared.sharedZoneID
            )
            record.parent = CKRecord.Reference(recordID: listRecordID, action: .none)
            print("[Wisped] Task parent set to SharedList: \(listRecordName)")
        }
        
        return record
    }
    
    // MARK: - Display Helpers
    
    /// Whether this task was created by the current user
    var isCreatedByMe: Bool {
        let myID = WispedConstants.sharedDefaults.string(forKey: WispedConstants.DefaultsKey.currentUserRecordName) ?? ""
        return createdBy == myID
    }
    
    /// Whether this task is assigned to the current user
    var isAssignedToMe: Bool {
        let myID = WispedConstants.sharedDefaults.string(forKey: WispedConstants.DefaultsKey.currentUserRecordName) ?? ""
        return assignedTo == myID
    }
    
    /// Human-readable status label
    var statusLabel: String {
        switch status {
        case .pending: return "Pending"
        case .accepted: return "Accepted"
        case .rejected: return "Declined"
        case .completed: return "Done"
        }
    }
}
