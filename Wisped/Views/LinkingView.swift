// LinkingView.swift
// Target Membership: WispedApp

import SwiftUI

struct LinkingView: View {
    
    @EnvironmentObject var linkingManager: LinkingManager
    
    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            
            // App icon / illustration placeholder
            Image(systemName: "paperplane.circle.fill")
                .font(.system(size: 80))
                .foregroundStyle(.tint)
            
            VStack(spacing: 12) {
                Text("Wisped")
                    .font(.largeTitle.bold())
                
                Text("Share the load together")
                    .font(.title3)
                    .foregroundColor(.secondary)
            }
            
            VStack(spacing: 8) {
                Text("Link with your partner to start sharing tasks.")
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                
                Text("An invite will be sent via Messages.")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 40)
            
            Spacer()
            
            // Link button
            Button(action: startLinking) {
                HStack {
                    if linkingManager.isProcessing {
                        ProgressView()
                            .tint(.white)
                    }
                    Text("Link with Partner")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(linkingManager.isProcessing)
            .padding(.horizontal, 24)
            
            // Error display
            if let error = linkingManager.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.red)
                    .padding(.horizontal, 24)
            }
            
            Spacer()
                .frame(height: 40)
        }
    }
    
    // MARK: - Actions
    
    private func startLinking() {
        Task {
            await linkingManager.initiateLinking()
        }
    }
}
