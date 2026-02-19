// ContentView.swift
// Target Membership: WispedApp

import SwiftUI

struct ContentView: View {
    
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var linkingManager: LinkingManager
    @EnvironmentObject var taskStore: TaskStore
    
    var body: some View {
        Group {
            if !appState.isInitialized {
                // Loading state
                VStack(spacing: 16) {
                    ProgressView()
                    Text("Setting up Wisped…")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            } else if let error = appState.iCloudError {
                // iCloud unavailable
                iCloudErrorView(message: error)
            } else if linkingManager.partnerDisconnected {
                // Partner broke the link
                PartnerDisconnectedView()
            } else if linkingManager.linkState == .linked {
                // Linked — show main task interface
                TaskListView()
            } else if linkingManager.linkState == .waitingForPartner {
                // Invite sent — waiting for partner to accept
                WaitingForPartnerView()
            } else {
                // Not linked — show linking screen
                LinkingView()
            }
        }
        .animation(.easeInOut, value: linkingManager.linkState)
        .animation(.easeInOut, value: linkingManager.partnerDisconnected)
    }
    
    // MARK: - iCloud Error
    
    @ViewBuilder
    private func iCloudErrorView(message: String) -> some View {
        VStack(spacing: 24) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 56))
                .foregroundColor(.secondary)
            
            Text("iCloud Required")
                .font(.title2.bold())
            
            Text(message)
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }
}
