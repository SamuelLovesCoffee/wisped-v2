// Constants.swift
// Shared between Wisped App and Messages Extension
// Target Membership: WispedApp, WispedMessages

import Foundation
import CloudKit

enum WispedConstants {
    
    // MARK: - App Version
    
    static let appVersion = "1.1.0"
    
    // MARK: - CloudKit
    
    /// CloudKit container identifier — must match the container configured in Xcode capabilities
    static let cloudKitContainerID = "iCloud.app.wisped"
    
    /// The CKContainer instance used throughout the app
    static let container = CKContainer(identifier: cloudKitContainerID)
    
    /// Custom record zone name for the shared list data
    static let sharedZoneName = "WispedSharedZone"
    
    // MARK: - Record Types
    
    /// CloudKit record type names — must match the schema deployed in CloudKit Dashboard
    enum RecordType {
        static let sharedList = "SharedList"
        static let task = "Task"
    }
    
    // MARK: - Record Fields
    
    enum SharedListField {
        static let title = "title"
        static let createdAt = "createdAt"
        static let ownerName = "ownerName"
        /// Set by a departing participant to signal they've left the shared zone
        static let departedBy = "departedBy"
    }
    
    enum TaskField {
        static let title = "title"
        static let status = "status"
        static let createdBy = "createdBy"
        static let assignedTo = "assignedTo"
        static let listRef = "listRef"
        static let createdAt = "createdAt"
        static let updatedAt = "updatedAt"
        static let completedBy = "completedBy"
        static let completedAt = "completedAt"
        static let attachment = "photoAsset"  // CloudKit field name kept for schema compat
        static let attachmentName = "attachmentName"
    }
    
    // MARK: - Task Status Values
    
    enum TaskStatus: String, CaseIterable {
        case pending = "pending"
        case accepted = "accepted"
        case rejected = "rejected"
        case completed = "completed"
    }
    
    // MARK: - App Groups
    
    /// App Group identifier for sharing data between main app and extension
    static let appGroupID = "group.app.wisped"
    
    /// UserDefaults suite backed by the App Group
    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupID)!
    }
    
    // MARK: - Local Persistence Keys (stored in shared UserDefaults)
    
    enum DefaultsKey {
        /// Whether the user has completed linking with a partner
        static let isLinked = "wisped_isLinked"
        
        /// The CKRecord.ID.recordName of the SharedList record
        static let sharedListRecordName = "wisped_sharedListRecordName"
        
        /// The zone name where shared data lives
        static let sharedZoneID = "wisped_sharedZoneID"
        
        /// The zone owner name (CKRecordZone.ID.ownerName) — needed for participants
        static let sharedZoneOwnerName = "wisped_sharedZoneOwnerName"
        
        /// Whether this user is the owner of the shared zone (vs participant)
        static let isZoneOwner = "wisped_isZoneOwner"
        
        /// The current user's CloudKit record name (for identifying who created/completed tasks)
        static let currentUserRecordName = "wisped_currentUserRecordName"
        
        /// Partner's display name (if available)
        static let partnerName = "wisped_partnerName"
        
        /// Locally queued tasks created offline by the extension (JSON array)
        static let pendingOfflineTasks = "wisped_pendingOfflineTasks"
        
        /// The ACTUAL CloudKit record name of the zone owner (never __defaultOwner__)
        /// Used in iMessage URLs so both sender and receiver can identify the zone correctly
        static let actualOwnerRecordName = "wisped_actualOwnerRecordName"
        
        /// Last time the user opened the app — used to calculate badge count
        static let lastSeenDate = "wisped_lastSeenDate"
        
        /// Persisted task statuses — survives app termination for change detection
        static let knownTaskStates = "wisped_knownTaskStates"
        
        /// Current badge count — persisted so background pushes can increment it
        static let badgeCount = "wisped_badgeCount"
        
        /// Persisted task titles — for showing names in deletion notifications
        static let knownTaskTitles = "wisped_knownTaskTitles"
        
        /// Prefix for caching transcript bubble status in UserDefaults
        static let bubbleStatusPrefix = "wisped_bubble_"
        
        /// Whether the user has sent an invite and is waiting for partner to accept
        static let isWaitingForPartner = "wisped_isWaitingForPartner"
        
        /// The pending CKShare URL string — stored so user can resend the invite
        static let pendingShareURL = "wisped_pendingShareURL"
    }
    
    // MARK: - Messages Extension
    
    /// URL scheme for opening the main app from iMessage bubbles
    static let urlScheme = "wisped"
    
    /// URL scheme keys encoded in MSMessage URLs for task identification
    enum MessageKey {
        static let recordName = "recordName"
        static let zoneName = "zoneName"
        static let zoneOwnerName = "zoneOwnerName"
        static let taskTitle = "title"
        static let action = "action" // "created", "accepted", "rejected"
        static let createdBy = "createdBy" // Creator's record name — used to prevent self-accept
    }
}
