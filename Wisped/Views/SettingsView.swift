// SettingsView.swift
// Target Membership: WispedApp

import SwiftUI

struct SettingsView: View {
    
    @EnvironmentObject var linkingManager: LinkingManager
    @EnvironmentObject var taskStore: TaskStore
    @Environment(\.dismiss) private var dismiss
    @State private var showUnlinkConfirmation = false
    
    var body: some View {
        NavigationStack {
            List {
                // Link status
                Section {
                    HStack {
                        Label("Status", systemImage: "link")
                        Spacer()
                        Text(linkingManager.linkState == .linked ? "Linked" : "Not linked")
                            .foregroundColor(.secondary)
                    }
                    
                    if linkingManager.linkState == .linked {
                        HStack {
                            Label("Total Wisps", systemImage: "list.bullet")
                            Spacer()
                            Text("\(taskStore.tasks.count)")
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text("Partnership")
                }
                
                // Unlink
                if linkingManager.linkState == .linked {
                    Section {
                        Button(role: .destructive) {
                            showUnlinkConfirmation = true
                        } label: {
                            Label("Unlink from Partner", systemImage: "person.crop.circle.badge.minus")
                        }
                    } footer: {
                        Text("This will disconnect your shared list. Tasks already in CloudKit will remain until manually deleted.")
                    }
                }
                
                // About
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("1.0.0")
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("About")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Unlink from Partner?",
                isPresented: $showUnlinkConfirmation,
                titleVisibility: .visible
            ) {
                Button("Unlink", role: .destructive) {
                    linkingManager.unlink()
                    taskStore.tasks = []
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This will disconnect your shared task list. You can link with a new partner afterwards.")
            }
        }
    }
}
