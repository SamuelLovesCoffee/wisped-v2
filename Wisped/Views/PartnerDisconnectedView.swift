// PartnerDisconnectedView.swift
// Target Membership: WispedApp

import SwiftUI

struct PartnerDisconnectedView: View {
    
    @EnvironmentObject var linkingManager: LinkingManager
    
    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.1))
                    .frame(width: 100, height: 100)
                
                Image(systemName: "person.crop.circle.badge.minus")
                    .font(.system(size: 44))
                    .foregroundColor(.orange)
            }
            
            VStack(spacing: 12) {
                Text(NSLocalizedString("disconnected.title", comment: "Partner disconnected"))
                    .font(.title2.bold())
                
                Text(NSLocalizedString("disconnected.message", comment: "Your partner is no longer connected. You can send a new invite to reconnect."))
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            
            Spacer()
            
            Button {
                linkingManager.partnerDisconnected = false
            } label: {
                Text(NSLocalizedString("disconnected.button", comment: "Start Over"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            }
            .buttonStyle(.borderedProminent)
            .tint(.wispYellow)
            .foregroundColor(.black)
            .padding(.horizontal, 24)
            
            Spacer()
                .frame(height: 40)
        }
    }
}
