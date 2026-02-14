// LinkingManager.swift
// Target Membership: WispedApp

import Foundation
import CloudKit
import UIKit
import Combine

final class LinkingManager: NSObject, ObservableObject {
    
    static let shared = LinkingManager()
    
    @Published var linkState: LinkState = .notLinked
    @Published var isProcessing: Bool = false
    @Published var errorMessage: String?
    
    enum LinkState: Equatable {
        case notLinked
        case linkRequestSent
        case linked
    }
    
    private override init() {
        super.init()
        if WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked) {
            linkState = .linked
        }
        print("[Wisped] LinkingManager init — state: \(linkState)")
    }
    
    // MARK: - Link Flow (Owner)
    //
    // Strategy: Create the CKShare programmatically, save everything to CloudKit,
    // then present the share URL via a standard UIActivityViewController.
    // This avoids UICloudSharingController entirely.
    
    @MainActor
    func initiateLinking() async {
        print("[Wisped] ===== LINKING FLOW STARTED =====")
        errorMessage = nil
        isProcessing = true
        
        let ckManager = CloudKitManager.shared
        
        // Step 1: Check iCloud
        do {
            let status = try await ckManager.checkAccountStatus()
            print("[Wisped] Step 1 — iCloud status: \(status.rawValue)")
            guard status == .available else {
                errorMessage = "Please sign in to iCloud in Settings."
                isProcessing = false
                return
            }
        } catch {
            print("[Wisped] Step 1 FAILED: \(error)")
            errorMessage = "iCloud check failed: \(error.localizedDescription)"
            isProcessing = false
            return
        }
        
        // Step 2: Fetch user identity
        do {
            let name = try await ckManager.fetchCurrentUserRecordName()
            print("[Wisped] Step 2 — User: \(name)")
        } catch {
            print("[Wisped] Step 2 FAILED: \(error)")
            errorMessage = "Could not identify user: \(error.localizedDescription)"
            isProcessing = false
            return
        }
        
        // Step 3: Clean zone and create fresh one
        do {
            let zone = try await prepareCleanZone()
            print("[Wisped] Step 3 — Zone: \(zone.zoneID)")
        } catch {
            print("[Wisped] Step 3 FAILED: \(error)")
            errorMessage = "Zone setup failed: \(error.localizedDescription)"
            isProcessing = false
            return
        }
        
        // Step 4: Create SharedList record + CKShare, save to CloudKit
        let shareURL: URL
        do {
            shareURL = try await createAndSaveShare()
            print("[Wisped] Step 4 — Share URL: \(shareURL)")
        } catch {
            print("[Wisped] Step 4 FAILED: \(error)")
            errorMessage = "Share creation failed: \(error.localizedDescription)"
            isProcessing = false
            return
        }
        
        // Step 5: Present standard share sheet with the URL
        print("[Wisped] Step 5 — Presenting share sheet...")
        isProcessing = false
        
        presentShareSheet(with: shareURL)
    }
    
    // MARK: - Zone Preparation
    
    private func prepareCleanZone() async throws -> CKRecordZone {
        let db = CloudKitManager.shared.container.privateCloudDatabase
        let zoneID = CKRecordZone.ID(zoneName: WispedConstants.sharedZoneName, ownerName: CKCurrentUserDefaultName)
        
        // Delete any existing zone from previous attempts
        do {
            try await db.deleteRecordZone(withID: zoneID)
            print("[Wisped] Cleaned up old zone")
        } catch let error as CKError where error.code == .zoneNotFound {
            print("[Wisped] No old zone to clean")
        } catch {
            print("[Wisped] Zone cleanup warning: \(error)")
        }
        
        return try await CloudKitManager.shared.createSharedZone()
    }
    
    // MARK: - Create Share Programmatically
    
    private func createAndSaveShare() async throws -> URL {
        let ckManager = CloudKitManager.shared
        let zoneID = ckManager.sharedZoneID
        
        // Create the SharedList record
        let listModel = SharedListModel(ownerName: "Me")
        let listRecord = listModel.toCKRecord(in: zoneID)
        
        // Create the CKShare attached to this record
        let share = CKShare(rootRecord: listRecord)
        share[CKShare.SystemFieldKey.title] = "Wisped — Share the Load" as CKRecordValue
        share.publicPermission = .readWrite // Anyone with the link can join
        
        // Save both record and share in one operation
        print("[Wisped] Saving list record + share...")
        
        let savedRecords = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[CKRecord], Error>) in
            let operation = CKModifyRecordsOperation(
                recordsToSave: [listRecord, share],
                recordIDsToDelete: nil
            )
            operation.qualityOfService = .userInitiated
            
            var saved: [CKRecord] = []
            
            operation.perRecordSaveBlock = { recordID, result in
                switch result {
                case .success(let record):
                    print("[Wisped] Saved: \(recordID.recordName) (\(record.recordType))")
                    saved.append(record)
                case .failure(let error):
                    print("[Wisped] Save FAILED: \(recordID.recordName) — \(error)")
                }
            }
            
            operation.modifyRecordsResultBlock = { result in
                switch result {
                case .success:
                    continuation.resume(returning: saved)
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
            
            ckManager.container.privateCloudDatabase.add(operation)
        }
        
        print("[Wisped] ✅ Saved \(savedRecords.count) records")
        
        // Persist the list record name
        WispedConstants.sharedDefaults.set(
            listRecord.recordID.recordName,
            forKey: WispedConstants.DefaultsKey.sharedListRecordName
        )
        WispedConstants.sharedDefaults.set(true, forKey: WispedConstants.DefaultsKey.isLinked)
        
        // Get the share URL — this is what the partner taps to join
        guard let url = share.url else {
            throw WispedError.invalidRecord
        }
        
        print("[Wisped] Share URL obtained: \(url)")
        return url
    }
    
    // MARK: - Present Standard Share Sheet
    
    @MainActor
    private func presentShareSheet(with url: URL) {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootVC = windowScene.windows.first?.rootViewController else {
            errorMessage = "Could not present share sheet."
            return
        }
        
        // Find topmost view controller
        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }
        
        let text = "Join my Wisped shared list! Tap this link to connect:"
        let activityVC = UIActivityViewController(
            activityItems: [text, url],
            applicationActivities: nil
        )
        
        // iPad popover config
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = topVC.view
            popover.sourceRect = CGRect(
                x: topVC.view.bounds.midX,
                y: topVC.view.bounds.midY,
                width: 0, height: 0
            )
        }
        
        activityVC.completionWithItemsHandler = { [weak self] activityType, completed, _, error in
            if completed {
                print("[Wisped] Share sheet completed via: \(activityType?.rawValue ?? "unknown")")
                DispatchQueue.main.async {
                    self?.linkState = .linked
                }
            } else if let error = error {
                print("[Wisped] Share sheet error: \(error)")
                DispatchQueue.main.async {
                    self?.errorMessage = "Sharing failed: \(error.localizedDescription)"
                }
            } else {
                print("[Wisped] Share sheet cancelled")
                // Share was created in CloudKit already — still linked
                DispatchQueue.main.async {
                    self?.linkState = .linked
                }
            }
        }
        
        topVC.present(activityVC, animated: true) {
            print("[Wisped] ✅ Share sheet presented")
        }
    }
    
    // MARK: - Accept Share (Participant)
    
    func handleAcceptedShare(metadata: CKShare.Metadata) async {
        print("[Wisped] ===== ACCEPTING SHARE =====")
        await MainActor.run { isProcessing = true; errorMessage = nil }
        
        do {
            try await CloudKitManager.shared.acceptShare(metadata: metadata)
            print("[Wisped] ✅ Share accepted!")
            
            await MainActor.run {
                self.linkState = .linked
                self.isProcessing = false
            }
        } catch {
            print("[Wisped] ❌ Accept share failed: \(error)")
            await MainActor.run {
                self.errorMessage = "Failed to accept share: \(error.localizedDescription)"
                self.isProcessing = false
            }
        }
    }
    
    // MARK: - Unlink
    
    func unlink() {
        print("[Wisped] Unlinking...")
        CloudKitManager.shared.clearLocalLinkingState()
        linkState = .notLinked
    }
    
    // MARK: - Verify Link Status
    
    func verifyLinkStatus() async {
        guard linkState == .linked else { return }
        
        do {
            let ckManager = CloudKitManager.shared
            guard let listRecordName = WispedConstants.sharedDefaults.string(
                forKey: WispedConstants.DefaultsKey.sharedListRecordName
            ) else {
                print("[Wisped] Verify: No list record — unlinking")
                await MainActor.run { self.linkState = .notLinked }
                return
            }
            
            let recordID = CKRecord.ID(recordName: listRecordName, zoneID: ckManager.sharedZoneID)
            _ = try await ckManager.fetchRecord(withID: recordID)
            print("[Wisped] Verify: Link valid ✅")
        } catch {
            print("[Wisped] Verify failed: \(error)")
            if let ckError = error as? CKError,
               ckError.code == .unknownItem || ckError.code == .zoneNotFound {
                await MainActor.run { self.unlink() }
            }
        }
    }
}
