// TaskListView.swift
// Target Membership: WispedApp
// v1.1 — Removed balance counter, added undo toast, improved empty state

import SwiftUI

struct TaskListView: View {
    
    @EnvironmentObject var taskStore: TaskStore
    @State private var showingSettings = false
    @State private var selectedFilter: TaskFilter = .active
    
    enum TaskFilter: String, CaseIterable {
        case active = "Active"
        case completed = "Done"
        case all = "All"
    }
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Filter picker
                Picker("Filter", selection: $selectedFilter) {
                    ForEach(TaskFilter.allCases, id: \.self) { filter in
                        Text(LocalizedStringKey(filter.rawValue)).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                
                // Task list
                List {
                    if taskStore.isLoading && taskStore.tasks.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView(NSLocalizedString("list.loading", comment: "Loading wisps…"))
                            Spacer()
                        }
                        .listRowSeparator(.hidden)
                        .frame(height: 200)
                    } else if filteredTasks.isEmpty {
                        HStack {
                            Spacer()
                            emptyStateView
                            Spacer()
                        }
                        .listRowSeparator(.hidden)
                        .frame(height: 200)
                    } else {
                        ForEach(filteredTasks) { task in
                            TaskRowView(task: task)
                        }
                    }
                }
                .listStyle(.plain)
                .refreshable {
                    await taskStore.fetchTasks()
                }
            }
            .navigationTitle("Wisped")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            // Error banner
            .overlay(alignment: .bottom) {
                if let error = taskStore.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.red.cornerRadius(8))
                        .padding()
                        .transition(.move(edge: .bottom))
                }
            }
            // v1.1 — Undo toast for accidental completions
            .overlay(alignment: .bottom) {
                if taskStore.showUndoToast, let task = taskStore.lastCompletedTask {
                    HStack {
                        Text(NSLocalizedString("toast.completed", comment: "Marked as done"))
                            .font(.subheadline)
                            .foregroundColor(.white)
                        
                        Spacer()
                        
                        Button(NSLocalizedString("action.undo", comment: "Undo")) {
                            undoCompletion(task)
                        }
                        .font(.subheadline.bold())
                        .foregroundColor(.yellow)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(Color(.darkGray).cornerRadius(12))
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.25), value: taskStore.showUndoToast)
                }
            }
            .task {
                await taskStore.fetchTasks()
            }
        }
    }
    
    // MARK: - Filtered Tasks
    
    private var filteredTasks: [WispTask] {
        switch selectedFilter {
        case .active:
            return taskStore.tasks.filter { $0.status == .pending || $0.status == .accepted }
        case .completed:
            return taskStore.completedTasks
        case .all:
            return taskStore.tasks
        }
    }
    
    // MARK: - Empty State
    
    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: selectedFilter == .active ? "sparkles" : "checkmark.circle")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.5))
            
            Text(selectedFilter == .active
                 ? NSLocalizedString("empty.no_active", comment: "Nothing on the list")
                 : NSLocalizedString("empty.no_wisps", comment: "No wisps yet"))
                .font(.headline)
                .foregroundColor(.secondary)
            
            if selectedFilter == .active {
                Text(NSLocalizedString("empty.enjoy", comment: "Enjoy your evening ✨"))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            } else {
                Text(NSLocalizedString("empty.send_hint", comment: "Send a wisp from Messages to get started."))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
    
    // MARK: - Undo
    
    private func undoCompletion(_ task: WispTask) {
        Task {
            do {
                try await taskStore.reinstateTask(task)
            } catch {
                taskStore.errorMessage = "Failed to undo: \(error.localizedDescription)"
            }
        }
    }
}
