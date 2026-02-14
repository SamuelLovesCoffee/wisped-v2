// BalanceView.swift
// Target Membership: WispedApp

import SwiftUI

/// Shows a simple weekly balance of completed tasks between partners.
/// Designed as awareness, not gamification.
struct BalanceView: View {
    
    @EnvironmentObject var taskStore: TaskStore
    
    var body: some View {
        let myCount = taskStore.myCompletedThisWeek
        let partnerCount = taskStore.partnerCompletedThisWeek
        let total = myCount + partnerCount
        
        HStack(spacing: 16) {
            // My side
            VStack(alignment: .leading, spacing: 2) {
                Text("You")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                Text("\(myCount)")
                    .font(.title2.bold())
                    .foregroundColor(.blue)
            }
            
            // Balance bar
            if total > 0 {
                GeometryReader { geo in
                    let myWidth = geo.size.width * CGFloat(myCount) / CGFloat(total)
                    
                    HStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.blue)
                            .frame(width: max(myWidth, 4))
                        
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.purple.opacity(0.6))
                            .frame(width: max(geo.size.width - myWidth - 2, 4))
                    }
                }
                .frame(height: 8)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.secondary.opacity(0.2))
                    .frame(height: 8)
            }
            
            // Partner side
            VStack(alignment: .trailing, spacing: 2) {
                Text("Partner")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                Text("\(partnerCount)")
                    .font(.title2.bold())
                    .foregroundColor(.purple)
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.systemGray6))
        )
    }
}
