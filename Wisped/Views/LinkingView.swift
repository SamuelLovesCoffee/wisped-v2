// LinkingView.swift
// Target Membership: WispedApp
// v1.1 — Localized

import SwiftUI

struct LinkingView: View {
    
    @EnvironmentObject var linkingManager: LinkingManager
    
    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            
            Image("LinkPageIcon")
                .resizable()
                .scaledToFit()
                .frame(width: 100, height: 100)
                .cornerRadius(22)
            
            VStack(spacing: 12) {
                Text(NSLocalizedString("linking.title", comment: "Wisped"))
                    .font(.largeTitle.bold())
                
                Text(NSLocalizedString("linking.subtitle", comment: "Turn your messages into shared to-dos"))
                    .font(.title3)
                    .foregroundColor(.secondary)
            }
            
            VStack(spacing: 8) {
                Text(NSLocalizedString("linking.prompt", comment: "Link with your partner to start sharing."))
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                
                Text(NSLocalizedString("linking.method", comment: "Send an invite via Messages or AirDrop."))
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 40)
            
            Spacer()
            
            Button(action: startLinking) {
                HStack {
                    if linkingManager.isProcessing {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(NSLocalizedString("linking.button", comment: "Link with Partner"))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(linkingManager.isProcessing)
            .padding(.horizontal, 24)
            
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
    
    private func startLinking() {
        Task {
            await linkingManager.initiateLinking()
        }
    }
}
