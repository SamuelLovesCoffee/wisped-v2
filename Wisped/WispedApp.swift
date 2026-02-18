// WispedApp.swift
// Target Membership: WispedApp

import SwiftUI
import CloudKit
import UserNotifications

@main
struct WispedApp: App {
    
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    @StateObject private var appState = AppState.shared
    @StateObject private var linkingManager = LinkingManager.shared
    @StateObject private var taskStore = TaskStore.shared
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .environmentObject(linkingManager)
                .environmentObject(taskStore)
                .onAppear {
                    Task {
                        await appState.initialize()
                    }
                }
                // Path 1: Handle URLs — both CloudKit share URLs and wisped:// deep links
                .onOpenURL { url in
                    print("[Wisped] PATH 1 — onOpenURL: \(url)")
                    if url.scheme == WispedConstants.urlScheme {
                        // wisped:// deep link from iMessage bubble — just open the app
                        print("[Wisped] Deep link from iMessage — opening app")
                        Task {
                            await taskStore.fetchTasks()
                        }
                    } else {
                        acceptShareFromURL(url)
                    }
                }
                // Path 2: Handle CloudKit share delivered as NSUserActivity
                .onContinueUserActivity("com.apple.CloudKit.CKShareMetadata") { activity in
                    print("[Wisped] PATH 2 — onContinueUserActivity: CKShareMetadata")
                    if let metadata = activity.userInfo?["CKShareMetadata"] as? CKShare.Metadata {
                        print("[Wisped] PATH 2 — Got metadata from activity")
                        acceptShareFromMetadata(metadata)
                    }
                }
                // Path 3: Handle universal links (icloud.com share URLs)
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    print("[Wisped] PATH 3 — onContinueUserActivity: BrowsingWeb")
                    if let url = activity.webpageURL {
                        print("[Wisped] PATH 3 — URL: \(url)")
                        acceptShareFromURL(url)
                    }
                }
                // Refresh tasks and update badge when app comes to foreground
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        Task {
                            await linkingManager.verifyLinkStatus()
                            await taskStore.fetchTasks()
                            taskStore.clearBadge()
                        }
                    }
                }
        }
    }
    
    // MARK: - Share Acceptance Helpers
    
    private func acceptShareFromURL(_ url: URL) {
        print("[Wisped] Attempting to fetch share metadata for URL: \(url)")
        let container = WispedConstants.container
        
        Task {
            do {
                let metadata = try await container.shareMetadata(for: url)
                print("[Wisped] ✅ Got metadata from URL, accepting share...")
                await linkingManager.handleAcceptedShare(metadata: metadata)
                await taskStore.fetchTasks()
            } catch {
                print("[Wisped] ❌ Failed to get metadata from URL: \(error)")
                // The URL might not be a share URL, that's OK
                await MainActor.run {
                    linkingManager.errorMessage = "Could not accept share: \(error.localizedDescription)"
                }
            }
        }
    }
    
    private func acceptShareFromMetadata(_ metadata: CKShare.Metadata) {
        Task {
            await linkingManager.handleAcceptedShare(metadata: metadata)
            await taskStore.fetchTasks()
        }
    }
}

// MARK: - AppDelegate with Scene Configuration

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        print("[Wisped] AppDelegate didFinishLaunching")
        
        // Register for remote notifications (CloudKit silent push)
        application.registerForRemoteNotifications()
        
        // Set notification delegate so we can show notifications in foreground
        UNUserNotificationCenter.current().delegate = self
        
        return true
    }
    
    // Show notifications even when app is in foreground
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }
    
    // Provide a scene configuration that uses our custom SceneDelegate
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = WispedSceneDelegate.self
        print("[Wisped] Scene configuration created with WispedSceneDelegate")
        return config
    }
    
    func sceneDidBecomeActive(_ scene: UIScene) {
        Task {
            await LinkingManager.shared.verifyLinkStatus()
        }
    }
    
    // Path 4: AppDelegate level share acceptance (may not fire with scenes, but just in case)
    func application(
        _ application: UIApplication,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        print("[Wisped] PATH 4 — AppDelegate userDidAcceptCloudKitShareWith ✅")
        Task {
            await LinkingManager.shared.handleAcceptedShare(metadata: cloudKitShareMetadata)
            await TaskStore.shared.fetchTasks()
        }
    }
    
    // Remote notification handling — CloudKit silent push
    // This fires when a partner makes changes (creates/completes tasks)
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        print("[Wisped] 📨 Remote notification received")
        
        let notification = CKNotification(fromRemoteNotificationDictionary: userInfo)
        print("[Wisped] Subscription ID: \(notification?.subscriptionID ?? "nil")")
        
        if notification?.subscriptionID == "wisped-zone-changes" {
            print("[Wisped] CloudKit zone change — fetching tasks...")
            Task { @MainActor in
                await TaskStore.shared.fetchTasks()
                // Do NOT clear badge here — this is a background fetch
                // Badge should persist until user opens the app
                completionHandler(.newData)
            }
        } else {
            completionHandler(.noData)
        }
    }
    
    // Token registration feedback
    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        print("[Wisped] ✅ Registered for remote notifications (token: \(deviceToken.count) bytes)")
    }
    
    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        print("[Wisped] ❌ Failed to register for remote notifications: \(error)")
    }
}

// MARK: - Scene Delegate (handles CloudKit share acceptance at the scene level)

class WispedSceneDelegate: NSObject, UIWindowSceneDelegate {
    
    // Path 5: Scene delegate share acceptance — this is the primary path in iOS 15+
    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        print("[Wisped] PATH 5 — SceneDelegate userDidAcceptCloudKitShareWith ✅")
        Task {
            await LinkingManager.shared.handleAcceptedShare(metadata: cloudKitShareMetadata)
            await TaskStore.shared.fetchTasks()
        }
    }
    
    // Also handle URLs that come through the scene
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        print("[Wisped] PATH 6 — SceneDelegate openURLContexts")
        for context in URLContexts {
            let url = context.url
            print("[Wisped] PATH 6 — URL: \(url)")
            
            // wisped:// deep link — just open the app and refresh
            if url.scheme == WispedConstants.urlScheme {
                print("[Wisped] PATH 6 — Deep link, refreshing tasks")
                Task {
                    await TaskStore.shared.fetchTasks()
                }
                return
            }
            
            let container = WispedConstants.container
            Task {
                do {
                    let metadata = try await container.shareMetadata(for: url)
                    print("[Wisped] PATH 6 — Got metadata, accepting...")
                    await LinkingManager.shared.handleAcceptedShare(metadata: metadata)
                    await TaskStore.shared.fetchTasks()
                } catch {
                    print("[Wisped] PATH 6 — Not a share URL or failed: \(error)")
                }
            }
        }
    }
    
    // Handle user activity (universal links)
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        print("[Wisped] PATH 7 — SceneDelegate continueUserActivity: \(userActivity.activityType)")
        
        if let metadata = userActivity.userInfo?["CKShareMetadata"] as? CKShare.Metadata {
            print("[Wisped] PATH 7 — Found CKShareMetadata in activity")
            Task {
                await LinkingManager.shared.handleAcceptedShare(metadata: metadata)
                await TaskStore.shared.fetchTasks()
            }
        } else if let url = userActivity.webpageURL {
            print("[Wisped] PATH 7 — Found webpageURL: \(url)")
            let container = WispedConstants.container
            Task {
                do {
                    let metadata = try await container.shareMetadata(for: url)
                    await LinkingManager.shared.handleAcceptedShare(metadata: metadata)
                    await TaskStore.shared.fetchTasks()
                } catch {
                    print("[Wisped] PATH 7 — Failed: \(error)")
                }
            }
        }
    }
}
