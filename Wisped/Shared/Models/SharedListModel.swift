// SharedListModel.swift
// Shared between Wisped App and Messages Extension
// Target Membership: WispedApp, WispedMessages

import Foundation
import CloudKit

/// Represents the shared list that links two partners.
/// Each couple has exactly one SharedList record in CloudKit.
struct SharedListModel {
    
    /// The CKRecord.ID.recordName
    let id: String
    
    /// Display title (default: "Our Wisps")
    var title: String
    
    /// When the list was created
    var createdAt: Date
    
    /// Display name of the list owner
    var ownerName: String
    
    // MARK: - CloudKit Conversion
    
    init?(from record: CKRecord) {
        guard record.recordType == WispedConstants.RecordType.sharedList else { return nil }
        
        self.id = record.recordID.recordName
        self.title = record[WispedConstants.SharedListField.title] as? String ?? "Our Wisps"
        self.createdAt = record[WispedConstants.SharedListField.createdAt] as? Date ?? record.creationDate ?? Date()
        self.ownerName = record[WispedConstants.SharedListField.ownerName] as? String ?? "Unknown"
    }
    
    /// Create a new SharedList for initial setup
    init(title: String = "Our Wisps", ownerName: String) {
        self.id = UUID().uuidString
        self.title = title
        self.createdAt = Date()
        self.ownerName = ownerName
    }
    
    /// Convert to CKRecord for saving
    func toCKRecord(in zoneID: CKRecordZone.ID) -> CKRecord {
        let recordID = CKRecord.ID(recordName: id, zoneID: zoneID)
        let record = CKRecord(recordType: WispedConstants.RecordType.sharedList, recordID: recordID)
        record[WispedConstants.SharedListField.title] = title
        record[WispedConstants.SharedListField.createdAt] = createdAt
        record[WispedConstants.SharedListField.ownerName] = ownerName
        return record
    }
}
