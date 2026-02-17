// SettingsView.swift
// Target Membership: WispedApp
// v1.1 — Shows partner name, updated version

import SwiftUI

struct SettingsView: View {
    
    @EnvironmentObject var linkingManager: LinkingManager
    @EnvironmentObject var taskStore: TaskStore
    @Environment(\.dismiss) private var dismiss
    @State private var showUnlinkConfirmation = false
    
    private var partnerName: String? {
        WispedConstants.sharedDefaults.string(forKey: WispedConstants.DefaultsKey.partnerName)
    }
    
    var body: some View {
        NavigationStack {
            List {
                // Link status
                Section {
                    HStack {
                        Label(
                            NSLocalizedString("settings.status", comment: "Status"),
                            systemImage: "link"
                        )
                        Spacer()
                        if linkingManager.linkState == .linked {
                            if let name = partnerName, !name.isEmpty {
                                Text(String(format: NSLocalizedString("settings.linked_with", comment: "Linked with %@"), name))
                                    .foregroundColor(.secondary)
                            } else {
                                Text(NSLocalizedString("settings.linked", comment: "Linked"))
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            Text(NSLocalizedString("settings.not_linked", comment: "Not linked"))
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    if linkingManager.linkState == .linked {
                        HStack {
                            Label(
                                NSLocalizedString("settings.total_wisps", comment: "Total Wisps"),
                                systemImage: "list.bullet"
                            )
                            Spacer()
                            Text("\(taskStore.tasks.count)")
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text(NSLocalizedString("settings.section_partnership", comment: "Partnership"))
                }
                
                // Unlink
                if linkingManager.linkState == .linked {
                    Section {
                        Button(role: .destructive) {
                            showUnlinkConfirmation = true
                        } label: {
                            Label(
                                NSLocalizedString("settings.unlink", comment: "Unlink from Partner"),
                                systemImage: "person.crop.circle.badge.minus"
                            )
                        }
                    } footer: {
                        Text(NSLocalizedString("settings.unlink_footer", comment: "This will disconnect your shared list. Tasks already in CloudKit will remain until manually deleted."))
                    }
                }
                
                // About
                Section {
                    HStack {
                        Text(NSLocalizedString("settings.version", comment: "Version"))
                        Spacer()
                        Text(WispedConstants.appVersion)
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text(NSLocalizedString("settings.section_about", comment: "About"))
                }
            }
            .navigationTitle(NSLocalizedString("settings.title", comment: "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(NSLocalizedString("action.done", comment: "Done")) { dismiss() }
                }
            }
            .confirmationDialog(
                NSLocalizedString("settings.unlink_confirm_title", comment: "Unlink from Partner?"),
                isPresented: $showUnlinkConfirmation,
                titleVisibility: .visible
            ) {
                Button(NSLocalizedString("settings.unlink", comment: "Unlink"), role: .destructive) {
                    linkingManager.unlink()
                    taskStore.tasks = []
                    dismiss()
                }
                Button(NSLocalizedString("action.cancel", comment: "Cancel"), role: .cancel) {}
            } message: {
                Text(NSLocalizedString("settings.unlink_confirm_message", comment: "This will disconnect your shared task list. You can link with a new partner afterwards."))
            }
        }
    }
}
