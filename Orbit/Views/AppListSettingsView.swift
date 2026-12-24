import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppListSettingsView: View {
    @State private var excludedAppIDs = OrbitConfig.excludedAppIDs
    @State private var pinnedAppIDs = OrbitConfig.pinnedAppIDs
    @State private var onlyAppsWithWindows = OrbitConfig.onlyAppsWithWindows

    var body: some View {
        Section("settings.section.apps") {
            VStack(alignment: .leading, spacing: 2) {
                Toggle("settings.apps.only_windows", isOn: $onlyAppsWithWindows)
                    .accessibilityIdentifier("settings.apps.only_windows")
                    .onChange(of: onlyAppsWithWindows) { _, newValue in
                        OrbitConfig.onlyAppsWithWindows = newValue
                    }
                SettingsHint("settings.apps.only_windows_hint")
            }
            ruleRows(ids: excludedAppIDs, title: "settings.apps.excluded", exclude: true)
            ruleRows(ids: pinnedAppIDs, title: "settings.apps.pinned", exclude: false)
            VStack(alignment: .leading, spacing: 8) {
                if excludedAppIDs.isEmpty && pinnedAppIDs.isEmpty {
                    Text("settings.apps.empty")
                        .foregroundColor(.secondary)
                }
                HStack {
                    Button("settings.apps.exclude") { chooseApplications(exclude: true) }
                        .accessibilityIdentifier("settings.apps.exclude")
                    Button("settings.apps.pin") { chooseApplications(exclude: false) }
                        .accessibilityIdentifier("settings.apps.pin")
                }
                SettingsHint("settings.apps.pin_hint")
            }
            .padding(.vertical, 2)
        }
        .onAppear {
            excludedAppIDs = OrbitConfig.excludedAppIDs
            pinnedAppIDs = OrbitConfig.pinnedAppIDs
            onlyAppsWithWindows = OrbitConfig.onlyAppsWithWindows
        }
    }

    private func ruleRows(ids: Set<String>, title: LocalizedStringKey, exclude: Bool) -> some View {
        ForEach(ids.sorted(), id: \.self) { id in
            HStack(spacing: 9) {
                Image(nsImage: applicationURL(for: id).map { FileIcon.image(forPath: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle))
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(applicationName(for: id))
                    Text(title)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    if exclude {
                        excludedAppIDs.remove(id)
                        OrbitConfig.excludedAppIDs = excludedAppIDs
                    } else {
                        pinnedAppIDs.remove(id)
                        OrbitConfig.pinnedAppIDs = pinnedAppIDs
                    }
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help(Text("settings.apps.remove"))
                .accessibilityLabel(Text("settings.apps.remove"))
                .accessibilityIdentifier("settings.apps.remove.\(id)")
            }
        }
    }

    private func chooseApplications(exclude: Bool) {
        #if DEBUG
        if OrbitConfig.defaults !== UserDefaults.standard,
           let path = ProcessInfo.processInfo.environment["ORBIT_UI_TEST_APPLICATION_PATH"] {
            addApplications([URL(fileURLWithPath: path)], exclude: exclude)
            return
        }
        #endif

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = NSLocalizedString("settings.apps.choose", comment: "")
        panel.begin { response in
            guard response == .OK else { return }
            addApplications(panel.urls, exclude: exclude)
        }
    }

    private func addApplications(_ urls: [URL], exclude: Bool) {
        for url in urls {
            let id = Bundle(url: url)?.bundleIdentifier ?? url.path
            if exclude {
                excludedAppIDs.insert(id)
                pinnedAppIDs.remove(id)
            } else {
                pinnedAppIDs.insert(id)
                excludedAppIDs.remove(id)
            }
        }
        OrbitConfig.excludedAppIDs = excludedAppIDs
        OrbitConfig.pinnedAppIDs = pinnedAppIDs
    }

    private func applicationURL(for id: String) -> URL? {
        id.hasPrefix("/") ? URL(fileURLWithPath: id) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    private func applicationName(for id: String) -> String {
        guard let url = applicationURL(for: id) else { return id }
        return FileManager.default.displayName(atPath: url.path)
    }
}
