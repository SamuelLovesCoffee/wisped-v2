// TaskRowView.swift
// Target Membership: WispedApp

import SwiftUI

struct TaskRowView: View {
    
    let task: WispTask
    @EnvironmentObject var taskStore: TaskStore
    @State private var isProcessing = false
    
    var body: some View {
        HStack(spacing: 12) {
            // Tappable status icon — tap to complete
            Button {
                if task.status == .pending || task.status == .accepted {
                    markComplete()
                }
            } label: {
                statusIcon
            }
            .buttonStyle(.plain)
            .disabled(task.status == .completed || task.status == .rejected || isProcessing)
            
            // Task content
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.body)
                    .strikethrough(task.status == .completed)
                    .foregroundColor(task.status == .completed ? .secondary : .primary)
                
                HStack(spacing: 8) {
                    Label(
                        task.isCreatedByMe ? "You sent" : "Partner sent",
                        systemImage: task.isCreatedByMe ? "arrow.up.circle" : "arrow.down.circle"
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                    
                    Text(task.statusLabel)
                        .font(.caption2.bold())
                        .foregroundColor(statusColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(statusColor.opacity(0.12))
                        .cornerRadius(4)
                }
            }
            
            Spacer()
            
            if isProcessing {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteTask()
            } label: {
                Label("Delete", systemImage: "trash")
            }
            
            if task.status == .accepted || task.status == .pending {
                Button {
                    markComplete()
                } label: {
                    Label("Done", systemImage: "checkmark")
                }
                .tint(.green)
            }
        }
        .swipeActions(edge: .leading) {
            if task.status == .pending && task.isAssignedToMe {
                Button {
                    acceptTask()
                } label: {
                    Label("Accept", systemImage: "hand.thumbsup")
                }
                .tint(.blue)
                
                Button {
                    rejectTask()
                } label: {
                    Label("Decline", systemImage: "hand.thumbsdown")
                }
                .tint(.orange)
            }
        }
    }
    
    // MARK: - Status Icon (tappable for completion)
    
    @ViewBuilder
    private var statusIcon: some View {
        Group {
            switch task.status {
            case .pending:
                Image(systemName: "circle")
                    .foregroundColor(.orange)
            case .accepted:
                Image(systemName: "circle")
                    .foregroundColor(.blue)
            case .completed:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
            case .rejected:
                Image(systemName: "minus.circle")
                    .foregroundColor(.secondary)
            }
        }
        .font(.title3)
        .contentTransition(.symbolEffect(.replace))
        .animation(.easeInOut(duration: 0.3), value: task.status)
    }
    
    private var statusColor: Color {
        switch task.status {
        case .pending: return .orange
        case .accepted: return .blue
        case .completed: return .green
        case .rejected: return .secondary
        }
    }
    
    // MARK: - Actions
    
    private func acceptTask() {
        isProcessing = true
        Task {
            do {
                try await taskStore.acceptTask(task)
            } catch {
                taskStore.errorMessage = "Failed to accept: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
    
    private func rejectTask() {
        isProcessing = true
        Task {
            do {
                try await taskStore.rejectTask(task)
            } catch {
                taskStore.errorMessage = "Failed to decline: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
    
    private func markComplete() {
        isProcessing = true
        Task {
            do {
                try await taskStore.completeTask(task)
            } catch {
                taskStore.errorMessage = "Failed to complete: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
    
    private func deleteTask() {
        isProcessing = true
        Task {
            do {
                try await taskStore.deleteTask(task)
            } catch {
                taskStore.errorMessage = "Failed to delete: \(error.localizedDescription)"
            }
            isProcessing = false
        }
    }
}
