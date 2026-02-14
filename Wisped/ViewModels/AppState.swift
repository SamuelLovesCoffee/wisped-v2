// AppState.swift
// Target Membership: WispedApp

import Foundation
import CloudKit
import Combine

/// Tracks the global state of the app: iCloud availability, linking status, user identity.
@MainActor
final class AppState: ObservableObject {
    
    static let shared = AppState()
    
    // MARK: - Published
    
    @Published var iCloudAvailable: Bool = false
    @Published var isInitialized: Bool = false
    @Published var iCloudError: String?
    
    // MARK: - Init
    
    private init() {}
    
    // MARK: - Initialization
    
    /// Run on app launch: check iCloud, fetch user identity, verify link status, load tasks
    func initialize() async {
        // 1. Check iCloud account status
        do {
            let status = try await CloudKitManager.shared.checkAccountStatus()
            
            switch status {
            case .available:
                iCloudAvailable = true
            case .noAccount:
                iCloudError = "Please sign in to iCloud in Settings to use Wisped."
                iCloudAvailable = false
            case .restricted:
                iCloudError = "iCloud access is restricted on this device."
                iCloudAvailable = false
            case .couldNotDetermine:
                iCloudError = "Could not determine iCloud status. Please try again."
                iCloudAvailable = false
            case .temporarilyUnavailable:
                iCloudError = "iCloud is temporarily unavailable. Please try again later."
                iCloudAvailable = false
            @unknown default:
                iCloudError = "Unexpected iCloud status."
                iCloudAvailable = false
            }
        } catch {
            iCloudError = "Failed to check iCloud: \(error.localizedDescription)"
            iCloudAvailable = false
        }
        
        guard iCloudAvailable else {
            isInitialized = true
            return
        }
        
        // 2. Fetch current user record name
        do {
            _ = try await CloudKitManager.shared.fetchCurrentUserRecordName()
        } catch {
            print("[Wisped] Failed to fetch user record name: \(error)")
        }
        
        // 3. Verify link status (is the shared zone still accessible?)
        await LinkingManager.shared.verifyLinkStatus()
        
        // 4. If linked, fetch tasks
        if LinkingManager.shared.linkState == .linked {
            await TaskStore.shared.fetchTasks()
            
            // 5. Subscribe to changes
            do {
                try await CloudKitManager.shared.subscribeToChanges()
            } catch {
                print("[Wisped] Failed to subscribe to changes: \(error)")
                // Non-fatal — app still works, just won't get push updates
            }
        }
        
        isInitialized = true
    }
}
