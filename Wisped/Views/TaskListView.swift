// TaskListView.swift
// Target Membership: WispedApp

import SwiftUI

struct TaskListView: View {
    
    @EnvironmentObject var taskStore: TaskStore
    @State private var showingSettings = false
    @State private var showingAddTask = false
    @State private var newTaskTitle = ""
    @State private var selectedFilter: TaskFilter = .active
    
    enum TaskFilter: String, CaseIterable {
        case active = "Active"
        case completed = "Done"
        case all = "All"
    }
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Balance summary
                BalanceView()
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                
                Divider()
                
                // Filter picker
                Picker("Filter", selection: $selectedFilter) {
                    ForEach(TaskFilter.allCases, id: \.self) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)
                
                // Task list — always use List for pull-to-refresh support
                List {
                    if taskStore.isLoading && taskStore.tasks.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView("Loading wisps…")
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
                
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddTask = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
            .alert("New Wisp", isPresented: $showingAddTask) {
                TextField("What needs doing?", text: $newTaskTitle)
                Button("Send") {
                    createTask()
                }
                Button("Cancel", role: .cancel) {
                    newTaskTitle = ""
                }
            } message: {
                Text("Create a task for your partner")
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
            Image(systemName: "checkmark.circle")
                .font(.system(size: 48))
                .foregroundColor(.secondary.opacity(0.5))
            
            Text(selectedFilter == .active ? "No active wisps" : "No wisps yet")
                .font(.headline)
                .foregroundColor(.secondary)
            
            Text("Send a wisp from Messages\nor tap + to create one here.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
    }
    
    // MARK: - Actions
    
    private func createTask() {
        let title = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        
        newTaskTitle = ""
        
        Task {
            do {
                try await taskStore.createTaskForPartner(title: title)
            } catch {
                taskStore.errorMessage = "Failed to create task: \(error.localizedDescription)"
            }
        }
    }
}
