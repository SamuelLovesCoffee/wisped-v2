// CloudKitManager.swift
// Shared between Wisped App and Messages Extension
// Target Membership: WispedApp, WispedMessages

import Foundation
import CloudKit
import Combine

/// Central manager for all CloudKit operations.
/// Handles database selection (private vs shared) based on whether the user is the zone owner or participant.
final class CloudKitManager {
    
    static let shared = CloudKitManager()
    
    // MARK: - Properties
    
    let container: CKContainer
    
    /// Whether the current user is the owner of the shared zone
    var isZoneOwner: Bool {
        WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isZoneOwner)
    }
    
    /// The correct database for the current user:
    /// - Owner reads/writes from their private database
    /// - Participant reads/writes from the shared database
    var activeDatabase: CKDatabase {
        if isZoneOwner {
            return container.privateCloudDatabase
        } else {
            return container.sharedCloudDatabase
        }
    }
    
    /// The zone ID for database operations.
    /// - Owner: uses __defaultOwner__ (standard for private DB)
    /// - Participant: uses the actual owner record name (required for shared DB)
    var sharedZoneID: CKRecordZone.ID {
        let zoneName = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.sharedZoneID
        ) ?? WispedConstants.sharedZoneName
        
        let ownerName: String
        if isZoneOwner {
            ownerName = CKCurrentUserDefaultName
        } else {
            if let stored = WispedConstants.sharedDefaults.string(
                forKey: WispedConstants.DefaultsKey.sharedZoneOwnerName
            ), !stored.isEmpty {
                ownerName = stored
            } else {
                // This should never happen — if it does, acceptShare didn't store the owner
                print("[Wisped] ⚠️ CRITICAL: Participant has no stored zone owner! Falling back to __defaultOwner__ which WILL fail.")
                print("[Wisped] ⚠️ isZoneOwner=\(isZoneOwner), isLinked=\(WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked))")
                ownerName = CKCurrentUserDefaultName
            }
        }
        
        return CKRecordZone.ID(zoneName: zoneName, ownerName: ownerName)
    }
    
    /// The ACTUAL owner record name — used for iMessage URL embedding.
    /// Never __defaultOwner__, always the real CloudKit user record name.
    var actualOwnerRecordName: String {
        WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.actualOwnerRecordName
        ) ?? WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.sharedZoneOwnerName
        ) ?? CKCurrentUserDefaultName
    }
    
    // MARK: - Init
    
    private init() {
        self.container = WispedConstants.container
    }
    
    // MARK: - User Identity
    
    func fetchCurrentUserRecordName() async throws -> String {
        if let cached = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) {
            return cached
        }
        
        let userRecordID = try await container.userRecordID()
        let recordName = userRecordID.recordName
        
        WispedConstants.sharedDefaults.set(recordName, forKey: WispedConstants.DefaultsKey.currentUserRecordName)
        return recordName
    }
    
    func checkAccountStatus() async throws -> CKAccountStatus {
        try await container.accountStatus()
    }
    
    // MARK: - Zone Management
    
    func createSharedZone() async throws -> CKRecordZone {
        let zone = CKRecordZone(zoneName: WispedConstants.sharedZoneName)
        let savedZone = try await container.privateCloudDatabase.save(zone)
        
        // Get the actual user record name (not __defaultOwner__)
        let actualRecordName = try await fetchCurrentUserRecordName()
        
        WispedConstants.sharedDefaults.set(savedZone.zoneID.zoneName, forKey: WispedConstants.DefaultsKey.sharedZoneID)
        WispedConstants.sharedDefaults.set(CKCurrentUserDefaultName, forKey: WispedConstants.DefaultsKey.sharedZoneOwnerName)
        WispedConstants.sharedDefaults.set(true, forKey: WispedConstants.DefaultsKey.isZoneOwner)
        WispedConstants.sharedDefaults.set(actualRecordName, forKey: WispedConstants.DefaultsKey.actualOwnerRecordName)
        WispedConstants.sharedDefaults.synchronize()
        
        print("[Wisped] Zone created — name: \(savedZone.zoneID.zoneName), actualOwner: \(actualRecordName)")
        return savedZone
    }
    
    // MARK: - Record Operations
    
    func saveRecord(_ record: CKRecord) async throws -> CKRecord {
        print("[Wisped] Saving \(record.recordType) to \(isZoneOwner ? "private" : "shared") DB, zone: \(record.recordID.zoneID.ownerName)")
        return try await activeDatabase.save(record)
    }
    
    func fetchRecord(withID recordID: CKRecord.ID) async throws -> CKRecord {
        try await activeDatabase.record(for: recordID)
    }
    
    func fetchRecords(ofType recordType: String) async throws -> [CKRecord] {
        let zoneID = sharedZoneID
        print("[Wisped] Fetching \(recordType) — DB: \(isZoneOwner ? "private" : "shared"), zone: \(zoneID.zoneName), owner: \(zoneID.ownerName)")
        
        let predicate = NSPredicate(value: true)
        let query = CKQuery(recordType: recordType, predicate: predicate)
        query.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        
        let (results, _) = try await activeDatabase.records(
            matching: query,
            inZoneWith: zoneID,
            resultsLimit: 200
        )
        
        let records = results.compactMap { _, result in try? result.get() }
        print("[Wisped] Fetched \(records.count) \(recordType) records")
        return records
    }
    
    func updateRecord(
        recordID: CKRecord.ID,
        fields: [String: CKRecordValue?]
    ) async throws -> CKRecord {
        let record = try await fetchRecord(withID: recordID)
        for (key, value) in fields {
            record[key] = value
        }
        return try await saveRecord(record)
    }
    
    func deleteRecord(recordID: CKRecord.ID) async throws {
        try await activeDatabase.deleteRecord(withID: recordID)
        print("[Wisped] Deleted record: \(recordID.recordName)")
    }
    
    // MARK: - Accept Share (Participant)
    //
    // For zone-wide shares, we get the zone info from the CKShare record itself.
    // Then we query the shared zone to find the SharedList record.
    
    func acceptShare(metadata: CKShare.Metadata) async throws {
        print("[Wisped] CloudKit acceptShare starting...")
        
        let operation = CKAcceptSharesOperation(shareMetadatas: [metadata])
        operation.qualityOfService = .userInitiated
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            operation.acceptSharesResultBlock = { result in
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
            self.container.add(operation)
        }
        
        print("[Wisped] CKAcceptSharesOperation succeeded")
        
        // Resolve the actual owner record name — try multiple sources
        let shareRecordID = metadata.share.recordID
        let zoneID = shareRecordID.zoneID
        
        print("[Wisped] Zone from share.recordID — name: \(zoneID.zoneName), owner: \(zoneID.ownerName)")
        
        // The owner name from the share might be __defaultOwner__ for zone-wide shares.
        // Use ownerIdentity as the authoritative source for the actual record name.
        let actualOwner: String
        if let ownerRecordID = metadata.ownerIdentity.userRecordID {
            actualOwner = ownerRecordID.recordName
            print("[Wisped] Owner from metadata.ownerIdentity: \(actualOwner)")
        } else if zoneID.ownerName != CKCurrentUserDefaultName && zoneID.ownerName != "__defaultOwner__" {
            actualOwner = zoneID.ownerName
            print("[Wisped] Owner from share zoneID: \(actualOwner)")
        } else {
            // Last resort — this shouldn't happen
            print("[Wisped] ⚠️ Could not determine actual owner name!")
            actualOwner = zoneID.ownerName
        }
        
        // Build the correct zone ID with the actual owner name
        let resolvedZoneID = CKRecordZone.ID(zoneName: zoneID.zoneName, ownerName: actualOwner)
        
        print("[Wisped] Resolved zone — name: \(resolvedZoneID.zoneName), owner: \(resolvedZoneID.ownerName)")
        
        // Persist zone info
        WispedConstants.sharedDefaults.set(resolvedZoneID.zoneName, forKey: WispedConstants.DefaultsKey.sharedZoneID)
        WispedConstants.sharedDefaults.set(resolvedZoneID.ownerName, forKey: WispedConstants.DefaultsKey.sharedZoneOwnerName)
        WispedConstants.sharedDefaults.set(resolvedZoneID.ownerName, forKey: WispedConstants.DefaultsKey.actualOwnerRecordName)
        WispedConstants.sharedDefaults.set(false, forKey: WispedConstants.DefaultsKey.isZoneOwner)
        WispedConstants.sharedDefaults.set(true, forKey: WispedConstants.DefaultsKey.isLinked)
        
        // Cache User B's own record name
        _ = try? await fetchCurrentUserRecordName()
        
        // Query the shared zone to find the SharedList record
        print("[Wisped] Querying shared zone for SharedList...")
        let predicate = NSPredicate(value: true)
        let query = CKQuery(recordType: WispedConstants.RecordType.sharedList, predicate: predicate)
        
        let db = container.sharedCloudDatabase
        let (results, _) = try await db.records(
            matching: query,
            inZoneWith: resolvedZoneID,
            resultsLimit: 1
        )
        
        if let (_, result) = results.first,
           let record = try? result.get() {
            let listRecordName = record.recordID.recordName
            WispedConstants.sharedDefaults.set(listRecordName, forKey: WispedConstants.DefaultsKey.sharedListRecordName)
            print("[Wisped] Found SharedList: \(listRecordName)")
        } else {
            print("[Wisped] Warning: No SharedList found in shared zone (tasks will still work)")
        }
        
        WispedConstants.sharedDefaults.synchronize()
        
        print("[Wisped] ✅ Persisted — isZoneOwner: false, zone: \(resolvedZoneID.zoneName), owner: \(resolvedZoneID.ownerName)")
    }
    
    // MARK: - Subscriptions
    
    func subscribeToChanges() async throws {
        let subscriptionID = "wisped-zone-changes"
        
        // Check if subscription already exists
        do {
            _ = try await activeDatabase.subscription(for: subscriptionID)
            print("[Wisped] Subscription already exists ✅")
            return
        } catch {
            // Subscription doesn't exist, create it
            print("[Wisped] Creating new subscription...")
        }
        
        let subscription = CKRecordZoneSubscription(
            zoneID: sharedZoneID,
            subscriptionID: subscriptionID
        )
        
        let notificationInfo = CKSubscription.NotificationInfo()
        notificationInfo.shouldSendContentAvailable = true
        subscription.notificationInfo = notificationInfo
        
        _ = try await activeDatabase.save(subscription)
    }
    
    // MARK: - Unlink
    
    func clearLocalLinkingState() {
        let defaults = WispedConstants.sharedDefaults
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.isLinked)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.sharedListRecordName)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.sharedZoneID)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.sharedZoneOwnerName)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.isZoneOwner)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.currentUserRecordName)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.partnerName)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.pendingOfflineTasks)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.actualOwnerRecordName)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.lastSeenDate)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.knownTaskStates)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.knownTaskTitles)
        defaults.removeObject(forKey: WispedConstants.DefaultsKey.badgeCount)
    }
    
    // MARK: - Partner Discovery
    
    /// Attempt to discover partner's name from the CKShare participants.
    /// Call after linking is established. Falls back gracefully if names aren't available.
    func discoverPartnerName() async {
        do {
            // Fetch the share record from the zone
            let zoneID = sharedZoneID
            let db = activeDatabase
            
            // Query for the SharedList (which has the CKShare attached)
            let predicate = NSPredicate(value: true)
            let query = CKQuery(recordType: WispedConstants.RecordType.sharedList, predicate: predicate)
            
            let (results, _) = try await db.records(
                matching: query,
                inZoneWith: zoneID,
                resultsLimit: 1
            )
            
            guard let (_, result) = results.first,
                  let listRecord = try? result.get(),
                  let shareRef = listRecord.share else {
                print("[Wisped] No share found on SharedList record")
                return
            }
            
            // Fetch the CKShare record itself
            let shareRecord = try await db.record(for: shareRef.recordID)
            guard let share = shareRecord as? CKShare else {
                print("[Wisped] Could not cast to CKShare")
                return
            }
            
            let myRecordName = WispedConstants.sharedDefaults.string(
                forKey: WispedConstants.DefaultsKey.currentUserRecordName
            ) ?? ""
            
            // Find the participant that isn't us
            let allParticipants = [share.owner] + share.participants
            for participant in allParticipants {
                let participantID = participant.userIdentity.userRecordID?.recordName ?? ""
                
                // Skip ourselves
                if participantID == myRecordName { continue }
                
                // Try to get their name
                if let nameComponents = participant.userIdentity.nameComponents {
                    let formatter = PersonNameComponentsFormatter()
                    let name = formatter.string(from: nameComponents)
                    if !name.isEmpty {
                        WispedConstants.sharedDefaults.set(name, forKey: WispedConstants.DefaultsKey.partnerName)
                        print("[Wisped] Partner name discovered: \(name)")
                        return
                    }
                }
            }
            
            print("[Wisped] Partner name not available from CloudKit participants")
            
        } catch {
            print("[Wisped] Partner discovery error: \(error)")
        }
    }
}
