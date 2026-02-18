// WaitingForPartnerView.swift
// Target Membership: WispedApp

import SwiftUI

struct WaitingForPartnerView: View {
    
    @EnvironmentObject var linkingManager: LinkingManager
    @State private var pulse = false
    @State private var showCancelConfirm = false
    
    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            
            if linkingManager.partnerJoined {
                // Partner joined — brief celebration
                partnerJoinedContent
            } else {
                // Waiting state
                waitingContent
            }
            
            Spacer()
            
            if !linkingManager.partnerJoined {
                // Action buttons
                VStack(spacing: 12) {
                    Button(action: {
                        linkingManager.resendInvite()
                    }) {
                        HStack {
                            Image(systemName: "arrow.clockwise")
                            Text(NSLocalizedString("waiting.resend", comment: "Resend Invite"))
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.wispYellow)
                    .foregroundColor(.black)
                    .padding(.horizontal, 24)
                    
                    Button(action: {
                        showCancelConfirm = true
                    }) {
                        Text(NSLocalizedString("waiting.cancel", comment: "Cancel & Start Over"))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .padding(.bottom, 8)
                }
                
                if let error = linkingManager.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.red)
                        .padding(.horizontal, 24)
                }
            }
            
            Spacer()
                .frame(height: 40)
        }
        .animation(.easeInOut(duration: 0.5), value: linkingManager.partnerJoined)
        .alert(
            NSLocalizedString("waiting.cancel_confirm_title", comment: "Cancel Linking?"),
            isPresented: $showCancelConfirm
        ) {
            Button(NSLocalizedString("waiting.cancel_confirm_yes", comment: "Yes, Cancel"), role: .destructive) {
                linkingManager.cancelLinking()
            }
            Button(NSLocalizedString("action.cancel", comment: "Keep Waiting"), role: .cancel) {}
        } message: {
            Text(NSLocalizedString("waiting.cancel_confirm_message", comment: "This will delete your invite. You'll need to create a new one."))
        }
    }
    
    // MARK: - Waiting Content
    
    private var waitingContent: some View {
        VStack(spacing: 24) {
            ZStack {
                // Pulsing ring
                Circle()
                    .stroke(Color.wispYellow.opacity(0.3), lineWidth: 2)
                    .frame(width: 120, height: 120)
                    .scaleEffect(pulse ? 1.3 : 1.0)
                    .opacity(pulse ? 0 : 0.6)
                    .animation(
                        .easeInOut(duration: 1.5).repeatForever(autoreverses: false),
                        value: pulse
                    )
                
                Circle()
                    .fill(Color.wispYellow.opacity(0.1))
                    .frame(width: 100, height: 100)
                
                Image(systemName: "person.2.fill")
                    .font(.system(size: 36))
                    .foregroundColor(.wispYellow)
            }
            .onAppear { pulse = true }
            
            VStack(spacing: 12) {
                Text(NSLocalizedString("waiting.title", comment: "Waiting for your partner"))
                    .font(.title2.bold())
                
                Text(NSLocalizedString("waiting.subtitle", comment: "Your invite link has been created. Once your partner taps it, you'll be connected automatically."))
                    .font(.body)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            
            // Status hint
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(NSLocalizedString("waiting.checking", comment: "Checking for partner…"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }
    
    // MARK: - Partner Joined Celebration
    
    private var partnerJoinedContent: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.1))
                    .frame(width: 100, height: 100)
                
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundColor(.green)
            }
            
            VStack(spacing: 12) {
                Text(NSLocalizedString("waiting.joined_title", comment: "Partner connected!"))
                    .font(.title2.bold())
                
                let partnerName = WispedConstants.sharedDefaults.string(
                    forKey: WispedConstants.DefaultsKey.partnerName
                )
                if let name = partnerName {
                    Text(String(format: NSLocalizedString("waiting.joined_message_name", comment: "%@ is now linked with you."), name))
                        .font(.body)
                        .foregroundColor(.secondary)
                } else {
                    Text(NSLocalizedString("waiting.joined_message", comment: "You're all set. Start sending wisps!"))
                        .font(.body)
                        .foregroundColor(.secondary)
                }
            }
        }
        .transition(.scale.combined(with: .opacity))
    }
}
