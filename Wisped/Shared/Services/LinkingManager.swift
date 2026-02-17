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
        
        // Step 4: Create SharedList + ZONE-WIDE CKShare, save to CloudKit
        let shareURL: URL
        do {
            shareURL = try await createZoneWideShare()
            print("[Wisped] Step 4 — Share URL: \(shareURL)")
        } catch {
            print("[Wisped] Step 4 FAILED: \(error)")
            errorMessage = "Share creation failed: \(error.localizedDescription)"
            isProcessing = false
            return
        }
        
        // Step 5: Present standard share sheet
        print("[Wisped] Step 5 — Presenting share sheet...")
        isProcessing = false
        linkState = .linked
        
        presentShareSheet(with: shareURL)
    }
    
    // MARK: - Zone Preparation
    
    private func prepareCleanZone() async throws -> CKRecordZone {
        let db = CloudKitManager.shared.container.privateCloudDatabase
        let zoneID = CKRecordZone.ID(zoneName: WispedConstants.sharedZoneName, ownerName: CKCurrentUserDefaultName)
        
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
    
    // MARK: - Create Zone-Wide Share
    //
    // KEY CHANGE: Uses CKShare(recordZoneID:) instead of CKShare(rootRecord:)
    // This shares the ENTIRE zone, so ALL records (SharedList + Tasks) are accessible
    // to the participant. Without this, only the root record is shared.
    
    private func createZoneWideShare() async throws -> URL {
        let ckManager = CloudKitManager.shared
        let zoneID = ckManager.sharedZoneID
        
        // Create the SharedList record
        let listModel = SharedListModel(ownerName: "Me")
        let listRecord = listModel.toCKRecord(in: zoneID)
        
        // Create ZONE-WIDE share (not record-based)
        let share = CKShare(recordZoneID: zoneID)
        
        // Customize the sharing card appearance
        share[CKShare.SystemFieldKey.title] = "Wisped" as CKRecordValue
        share[CKShare.SystemFieldKey.shareType] = "Turn your messages into shared to-dos" as CKRecordValue
        
        // Add app icon as thumbnail if available
        if let iconImage = UIImage(named: "AppIcon"),
           let imageData = iconImage.pngData() {
            share[CKShare.SystemFieldKey.thumbnailImageData] = imageData as CKRecordValue
        }
        
        share.publicPermission = .readWrite
        
        print("[Wisped] Saving list record + zone-wide share...")
        
        // Save both in one operation
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let operation = CKModifyRecordsOperation(
                recordsToSave: [listRecord, share],
                recordIDsToDelete: nil
            )
            operation.qualityOfService = .userInitiated
            
            operation.perRecordSaveBlock = { recordID, result in
                switch result {
                case .success:
                    print("[Wisped] Saved: \(recordID.recordName) (type: \(recordID.zoneID))")
                case .failure(let error):
                    print("[Wisped] Save FAILED: \(recordID.recordName) — \(error)")
                }
            }
            
            operation.modifyRecordsResultBlock = { result in
                switch result {
                case .success:
                    continuation.resume()
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
            
            ckManager.container.privateCloudDatabase.add(operation)
        }
        
        print("[Wisped] ✅ Zone-wide share created")
        
        // Persist the list record name
        WispedConstants.sharedDefaults.set(
            listRecord.recordID.recordName,
            forKey: WispedConstants.DefaultsKey.sharedListRecordName
        )
        WispedConstants.sharedDefaults.set(true, forKey: WispedConstants.DefaultsKey.isLinked)
        WispedConstants.sharedDefaults.synchronize()
        
        guard let url = share.url else {
            throw WispedError.invalidRecord
        }
        
        return url
    }
    
    // MARK: - Present Share Sheet
    
    @MainActor
    private func presentShareSheet(with url: URL) {
        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootVC = windowScene.windows.first?.rootViewController else {
            errorMessage = "Could not present share sheet."
            return
        }
        
        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }
        
        let text = "I've created a Wisp list 💛 Tap the link to connect with me:"
        let activityVC = UIActivityViewController(
            activityItems: [text, url],
            applicationActivities: nil
        )
        
        // Exclude irrelevant share destinations
        activityVC.excludedActivityTypes = [
            .addToReadingList,
            .assignToContact,
            .print,
            .saveToCameraRoll,
            .openInIBooks
        ]
        
        if let popover = activityVC.popoverPresentationController {
            popover.sourceView = topVC.view
            popover.sourceRect = CGRect(
                x: topVC.view.bounds.midX,
                y: topVC.view.bounds.midY,
                width: 0, height: 0
            )
        }
        
        activityVC.completionWithItemsHandler = { activityType, completed, _, error in
            if completed {
                print("[Wisped] Share sent via: \(activityType?.rawValue ?? "unknown")")
            } else if let error = error {
                print("[Wisped] Share error: \(error)")
            } else {
                print("[Wisped] Share sheet dismissed")
            }
            // Already linked regardless — share exists in CloudKit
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
            let records = try await CloudKitManager.shared.fetchRecords(
                ofType: WispedConstants.RecordType.sharedList
            )
            if records.isEmpty {
                print("[Wisped] Verify: No SharedList found — unlinking")
                await MainActor.run { self.unlink() }
            } else {
                print("[Wisped] Verify: Link valid ✅ (\(records.count) list(s))")
            }
        } catch {
            print("[Wisped] Verify failed: \(error)")
            if let ckError = error as? CKError,
               ckError.code == .zoneNotFound {
                await MainActor.run { self.unlink() }
            }
        }
    }
}
