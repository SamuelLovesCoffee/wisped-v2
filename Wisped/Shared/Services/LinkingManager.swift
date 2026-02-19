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
    @Published var partnerJoined: Bool = false
    @Published var partnerDisconnected: Bool = false
    
    enum LinkState: Equatable {
        case notLinked
        case waitingForPartner
        case linked
    }
    
    /// The share URL persisted so user can resend the invite
    var pendingShareURL: URL? {
        get {
            guard let str = WispedConstants.sharedDefaults.string(
                forKey: WispedConstants.DefaultsKey.pendingShareURL
            ) else { return nil }
            return URL(string: str)
        }
        set {
            WispedConstants.sharedDefaults.set(newValue?.absoluteString, forKey: WispedConstants.DefaultsKey.pendingShareURL)
        }
    }
    
    private var pollTimer: Timer?
    
    private override init() {
        super.init()
        restoreState()
        print("[Wisped] LinkingManager init — state: \(linkState)")
    }
    
    /// Restore state from UserDefaults on launch
    private func restoreState() {
        if WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isLinked) {
            linkState = .linked
        } else if WispedConstants.sharedDefaults.bool(forKey: WispedConstants.DefaultsKey.isWaitingForPartner) {
            linkState = .waitingForPartner
            startPollingForPartner()
        }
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
        
        // Step 5: Transition to waiting state (NOT linked yet)
        print("[Wisped] Step 5 — Transitioning to waitingForPartner")
        isProcessing = false
        pendingShareURL = shareURL
        WispedConstants.sharedDefaults.set(true, forKey: WispedConstants.DefaultsKey.isWaitingForPartner)
        WispedConstants.sharedDefaults.synchronize()
        linkState = .waitingForPartner
        
        // Present share sheet
        presentShareSheet(with: shareURL)
        
        // Start polling for partner
        startPollingForPartner()
    }
    
    // MARK: - Resend Invite
    
    @MainActor
    func resendInvite() {
        guard let url = pendingShareURL else {
            errorMessage = "No pending invite found. Please start over."
            return
        }
        presentShareSheet(with: url)
    }
    
    // MARK: - Cancel Linking (undo everything)
    
    @MainActor
    func cancelLinking() {
        print("[Wisped] Cancelling link — cleaning up...")
        stopPolling()
        
        // Delete the zone to clean up
        Task {
            let db = CloudKitManager.shared.container.privateCloudDatabase
            let zoneID = CKRecordZone.ID(
                zoneName: WispedConstants.sharedZoneName,
                ownerName: CKCurrentUserDefaultName
            )
            do {
                try await db.deleteRecordZone(withID: zoneID)
                print("[Wisped] Zone deleted after cancel")
            } catch {
                print("[Wisped] Zone delete on cancel: \(error)")
            }
        }
        
        pendingShareURL = nil
        WispedConstants.sharedDefaults.removeObject(forKey: WispedConstants.DefaultsKey.isWaitingForPartner)
        CloudKitManager.shared.clearLocalLinkingState()
        linkState = .notLinked
    }
    
    // MARK: - Partner Polling
    //
    // Checks CKShare participants every 5 seconds.
    // When a second participant appears with .accepted status → partner joined.
    
    func startPollingForPartner() {
        stopPolling()
        print("[Wisped] 🔄 Starting partner poll...")
        
        DispatchQueue.main.async {
            self.pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                Task { await self.checkForPartner() }
            }
        }
        
        // Also check immediately
        Task { await checkForPartner() }
    }
    
    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
    
    
    
    @MainActor
    private func checkForPartner() async {
        guard linkState == .waitingForPartner else {
            stopPolling()
            return
        }
        
        do {
            let ckManager = CloudKitManager.shared
            
            // Fetch the zone-wide share directly by its well-known record name
            let share = try await ckManager.fetchZoneShare()
            
            // Check participants — owner is always there, look for a second one
            let myRecordName = WispedConstants.sharedDefaults.string(
                forKey: WispedConstants.DefaultsKey.currentUserRecordName
            ) ?? ""

            print("[Wisped] 🔄 Poll: myRecordName = \(myRecordName)")
            print("[Wisped] 🔄 Poll: total participants = \(share.participants.count)")
            for p in share.participants {
                let pid = p.userIdentity.userRecordID?.recordName ?? "nil"
                let role = p.role.rawValue
                let status = p.acceptanceStatus.rawValue
                print("[Wisped] 🔄   participant: \(pid) role=\(role) status=\(status)")
            }
            
            let acceptedParticipants = share.participants.filter {
                $0.acceptanceStatus == .accepted &&
                $0.role != .owner
            }
            
            print("[Wisped] 🔄 Poll: \(acceptedParticipants.count) accepted participant(s)")
            
            if !acceptedParticipants.isEmpty {
                // Partner joined!
                print("[Wisped] ✅ Partner detected! Transitioning to linked.")
                stopPolling()
                
                // Now mark as fully linked
                WispedConstants.sharedDefaults.set(true, forKey: WispedConstants.DefaultsKey.isLinked)
                WispedConstants.sharedDefaults.removeObject(forKey: WispedConstants.DefaultsKey.isWaitingForPartner)
                WispedConstants.sharedDefaults.removeObject(forKey: WispedConstants.DefaultsKey.pendingShareURL)
                WispedConstants.sharedDefaults.synchronize()
                
                // Briefly show the "partner joined" state before transitioning
                partnerJoined = true
                
                // Discover partner name
                await ckManager.discoverPartnerName()
                
                // Subscribe to changes
                try? await ckManager.subscribeToChanges()
                
                // Fire local notification
                postPartnerJoinedNotification()
                
                // Short delay so user sees the confirmation
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                
                linkState = .linked
                partnerJoined = false
            }
            
        } catch {
            print("[Wisped] 🔄 Poll error: \(error)")
        }
    }
    
    private func postPartnerJoinedNotification() {
        let partnerName = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.partnerName
        )
        
        let content = UNMutableNotificationContent()
        content.title = "Partner joined! 🎉"
        if let name = partnerName {
            content.body = "\(name) is now connected. Start sending wisps!"
        } else {
            content.body = "Your partner is now connected. Start sending wisps!"
        }
        content.sound = .default
        
        let request = UNNotificationRequest(
            identifier: "wisped_partner_joined",
            content: content,
            trigger: nil
        )
        
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("[Wisped] Partner joined notification error: \(error)")
            }
        }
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
    // NOTE: Does NOT set isLinked = true anymore.
    // That only happens when a partner is confirmed via polling.
    
    private func createZoneWideShare() async throws -> URL {
        let ckManager = CloudKitManager.shared
        let zoneID = ckManager.sharedZoneID
        
        let listModel = SharedListModel(ownerName: "Me")
        let listRecord = listModel.toCKRecord(in: zoneID)
        
        let share = CKShare(recordZoneID: zoneID)
        
        share[CKShare.SystemFieldKey.title] = "Wisped" as CKRecordValue
        share[CKShare.SystemFieldKey.shareType] = "Turn your messages into shared to-dos" as CKRecordValue
        
        share.publicPermission = .readWrite
        
        print("[Wisped] Saving list record + zone-wide share...")
        
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let operation = CKModifyRecordsOperation(
                recordsToSave: [listRecord, share],
                recordIDsToDelete: nil
            )
            operation.qualityOfService = .userInitiated
            
            operation.perRecordSaveBlock = { recordID, result in
                switch result {
                case .success:
                    print("[Wisped] Saved: \(recordID.recordName)")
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
        
        // Persist the list record name (but NOT isLinked)
        WispedConstants.sharedDefaults.set(
            listRecord.recordID.recordName,
            forKey: WispedConstants.DefaultsKey.sharedListRecordName
        )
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
                print("[Wisped] Share sheet dismissed (user can resend later)")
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
    
    /// Full unlink: cleans up CloudKit (zone deletion or share departure) then clears local state.
    /// Call from Settings when the user explicitly unlinks.
    @MainActor
    func unlink() {
        print("[Wisped] Unlinking...")
        stopPolling()
        
        // Capture CloudKit context BEFORE clearing local state (avoids race condition)
        let ckManager = CloudKitManager.shared
        let wasOwner = ckManager.isZoneOwner
        let capturedZoneID = ckManager.sharedZoneID
        let capturedDB = ckManager.activeDatabase
        let myRecordName = WispedConstants.sharedDefaults.string(
            forKey: WispedConstants.DefaultsKey.currentUserRecordName
        ) ?? ""
        
        // Fire-and-forget CloudKit cleanup so the partner can detect the departure
        Task {
            await ckManager.performCloudKitUnlink(
                wasOwner: wasOwner,
                myRecordName: myRecordName,
                zoneID: capturedZoneID,
                database: capturedDB
            )
        }
        
        // Immediately clear local state so the UI updates right away
        pendingShareURL = nil
        WispedConstants.sharedDefaults.removeObject(forKey: WispedConstants.DefaultsKey.isWaitingForPartner)
        ckManager.clearLocalLinkingState()
        linkState = .notLinked
    }
    
    // MARK: - Verify Link Status
    
    func verifyLinkStatus() async {
        guard linkState == .linked else { return }
        
        let ckManager = CloudKitManager.shared
        
        // First, check if the partner stamped the SharedList with departedBy (participant unlink path)
        let partnerDeparted = await ckManager.checkForPartnerDeparture()
        if partnerDeparted {
            print("[Wisped] Verify: Partner departure stamp detected — unlinking")
            await MainActor.run {
                self.partnerDisconnected = true
                self.unlink()
            }
            return
        }
        
        // Then, check if the zone share is still valid (owner unlink path)
        do {
            let share = try await ckManager.fetchZoneShare()
            
            let hasPartner = share.participants.contains {
                $0.acceptanceStatus == .accepted && $0.role != .owner
            }
            
            if hasPartner {
                print("[Wisped] Verify: Link valid ✅")
            } else {
                print("[Wisped] Verify: No accepted partner found — partner disconnected")
                await MainActor.run {
                    self.partnerDisconnected = true
                    self.unlink()
                }
            }
            
        } catch {
            print("[Wisped] Verify failed: \(error)")
            let shouldUnlink: Bool
            
            if let ckError = error as? CKError {
                switch ckError.code {
                case .zoneNotFound, .unknownItem:
                    // Zone was deleted (owner unlinked)
                    print("[Wisped] Verify: Zone/share no longer exists — partner deleted it")
                    shouldUnlink = true
                case .participantMayNeedVerification:
                    // Share access revoked
                    print("[Wisped] Verify: Participant verification required — share revoked")
                    shouldUnlink = true
                case .permissionFailure:
                    // No longer have access to the zone
                    print("[Wisped] Verify: Permission denied — share no longer accessible")
                    shouldUnlink = true
                default:
                    // Transient errors (network, etc.) — don't unlink
                    print("[Wisped] Verify: Transient error \(ckError.code.rawValue) — keeping link")
                    shouldUnlink = false
                }
            } else {
                // Non-CK errors — don't unlink on transient failures
                shouldUnlink = false
            }
            
            if shouldUnlink {
                await MainActor.run {
                    self.partnerDisconnected = true
                    self.unlink()
                }
            }
        }
    }
}
