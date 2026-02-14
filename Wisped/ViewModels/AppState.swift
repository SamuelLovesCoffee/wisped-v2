// AppState.swift
// Target Membership: WispedApp

import Foundation
import CloudKit
import Combine
import UserNotifications
import UIKit

@MainActor
final class AppState: ObservableObject {
    
    static let shared = AppState()
    
    @Published var iCloudAvailable: Bool = false
    @Published var isInitialized: Bool = false
    @Published var iCloudError: String?
    
    private init() {}
    
    func initialize() async {
        // 1. Check iCloud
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
        
        // 3. Request notification permissions
        await requestNotificationPermissions()
        
        // 4. Verify link status
        await LinkingManager.shared.verifyLinkStatus()
        
        // 5. If linked, fetch tasks and subscribe
        if LinkingManager.shared.linkState == .linked {
            await TaskStore.shared.fetchTasks()
            
            // Discover partner's name from CloudKit share
            await CloudKitManager.shared.discoverPartnerName()
            
            do {
                try await CloudKitManager.shared.subscribeToChanges()
            } catch {
                print("[Wisped] Failed to subscribe to changes: \(error)")
            }
        }
        
        isInitialized = true
    }
    
    private func requestNotificationPermissions() async {
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            print("[Wisped] Notification permission: \(granted ? "granted" : "denied")")
        } catch {
            print("[Wisped] Notification permission error: \(error)")
        }
    }
}
