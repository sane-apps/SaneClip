#if ENABLE_SYNC

    import SaneUI
    import SwiftUI

    private let syncReadableSecondary = Color.white

    struct SyncSettingsView: View {
        @State private var coordinator = SyncCoordinator.shared
        @State private var showResetConfirmation = false

        init(coordinator: SyncCoordinator = .shared) {
            _coordinator = State(initialValue: coordinator)
        }

        var body: some View {
            SaneSettingsPage {
                Text(String(localized: "Sync"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                CompactSection("iCloud") {
                    CompactToggle(
                        label: "iCloud Sync",
                        icon: "arrow.triangle.2.circlepath.icloud",
                        iconColor: SaneSettingsIconSemantic.sync.color,
                        isOn: $coordinator.isSyncEnabled
                    )

                    Text("Share clipboard history across your Apple devices")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(syncReadableSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 48) // under the "iCloud Sync" label
                        .padding(.trailing, 14)
                        .padding(.bottom, 12)

                    if coordinator.isSyncEnabled {
                        CompactDivider()
                        CompactRow("Status") {
                            StatusBadge(
                                coordinator.syncStatus.rawValue,
                                color: statusColor,
                                icon: statusSymbol
                            )
                        }
                    }
                }

                CompactSection("Activity") {
                    diagnosticsRow("Local Items", value: "\(coordinator.localItemCount)", icon: "doc.on.clipboard")

                    if let remoteItemCount = coordinator.remoteItemCount {
                        CompactDivider()
                        diagnosticsRow("Synced Items", value: "\(remoteItemCount)", icon: "arrow.triangle.2.circlepath")
                    }

                    CompactDivider()
                    diagnosticsRow("Connected Devices", value: "\(coordinator.connectedDevices.count)", icon: "desktopcomputer")

                    CompactDivider()
                    diagnosticsRow(
                        "Last Sync",
                        value: coordinator.lastSyncDate.map(relativeText) ?? "Never",
                        icon: "clock"
                    )

                    if coordinator.isSyncEnabled {
                        CompactDivider()
                        CompactRow("Check for new clips", icon: "arrow.clockwise", iconColor: .clipBlue) {
                            HStack(spacing: 10) {
                                if coordinator.isSyncingNow {
                                    ProgressView()
                                        .controlSize(.small)
                                        .accessibilityLabel("Syncing")
                                }
                                Button("Sync Now") {
                                    Task { await coordinator.syncNow() }
                                }
                                .buttonStyle(SaneActionButtonStyle(compact: true))
                                .disabled(coordinator.isSyncingNow)
                            }
                        }
                    }
                }

                if coordinator.isSyncEnabled, !coordinator.connectedDevices.isEmpty {
                    CompactSection("Connected Devices") {
                        ForEach(Array(coordinator.connectedDevices.enumerated()), id: \.offset) { index, device in
                            if index > 0 {
                                CompactDivider()
                            }

                            HStack(spacing: 10) {
                                Image(systemName: deviceIcon(for: device))
                                    .foregroundStyle(Color.clipBlue)
                                    .frame(width: 24, height: 16) // same icon column as CompactRow
                                Text(device)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                        }
                    }
                }

                if coordinator.canResetSyncState {
                    CompactSection("Actions") {
                        HStack(spacing: 12) {
                            Text("Reset iCloud Sync")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.9)
                            Spacer(minLength: 12)
                            Button("Reset Sync") {
                                showResetConfirmation = true
                            }
                            .buttonStyle(SaneActionButtonStyle(destructive: true, compact: true))
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .padding(.bottom, 6)

                        Text("Clears saved sync state on this device and reconnects to iCloud. Your local clipboard history stays on this device.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(syncReadableSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                    }
                }

                CompactSection("About Sync") {
                    infoRow("With history encryption on, clips are encrypted before they leave this Mac", icon: "lock.shield", color: .green)
                    CompactDivider()
                    infoRow("Encrypted clips cannot be opened on your other devices yet", icon: "exclamationmark.triangle", color: .orange)
                    CompactDivider()
                    infoRow("Uses your private iCloud storage — no third-party servers", icon: "icloud", color: Color.clipBlue)
                    CompactDivider()
                    infoRow("Images sync with your text clips", icon: "photo", color: Color.clipBlue)
                }
            }
            .alert("Reset iCloud Sync?", isPresented: $showResetConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Reset Sync", role: .destructive) {
                    coordinator.resetSyncStatePreservingLocalHistory()
                }
            } message: {
                Text("This clears saved sync state on this device and reconnects to iCloud sync. Your local clipboard history stays on this device.")
            }
        }

        private func relativeText(_ date: Date) -> String {
            let formatter = RelativeDateTimeFormatter()
            formatter.dateTimeStyle = .named // "now" right after a sync, not "in 0 seconds"
            return formatter.localizedString(for: date, relativeTo: Date())
        }

        private var statusSymbol: String {
            switch coordinator.syncStatus {
            case .idle:
                "checkmark.circle.fill"
            case .syncing:
                "arrow.triangle.2.circlepath"
            case .error:
                "exclamationmark.triangle.fill"
            case .disabled:
                "pause.circle.fill"
            case .noAccount:
                "person.crop.circle.badge.exclamationmark"
            case .unavailable:
                "icloud.slash"
            }
        }

        private var statusColor: Color {
            switch coordinator.syncStatus {
            case .idle:
                .green
            case .syncing:
                Color.clipBlue
            case .error:
                .red
            case .disabled:
                Color.white.opacity(0.35)
            case .noAccount, .unavailable:
                .orange
            }
        }

        private func diagnosticsRow(_ label: String, value: String, icon: String) -> some View {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(Color.clipBlue)
                    .frame(width: 24, height: 16) // same icon column as CompactRow
                Text(label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(value)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(syncReadableSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }

        private func infoRow(_ text: String, icon: String, color: Color) -> some View {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .frame(width: 24, height: 16) // same icon column as CompactRow
                Text(text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }

        private func deviceIcon(for device: String) -> String {
            let lower = device.lowercased()
            if lower.contains("mac") || lower.contains("imac") || lower.contains("macbook") {
                return "desktopcomputer"
            } else if lower.contains("ipad") {
                return "ipad"
            } else {
                return "iphone"
            }
        }
    }

#endif
