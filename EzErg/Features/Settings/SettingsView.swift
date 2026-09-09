import SwiftUI
import SwiftData

struct SettingsView: View {
    @Query private var settings: [AppSettings]

    var body: some View {
        NavigationStack {
            Form {
                if let settings = settings.first {
                    SettingsForm(settings: settings)
                } else {
                    Text("Loading settings...")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
        }
    }
}

private struct SettingsForm: View {
    @Bindable var settings: AppSettings
    @State private var ftpDraft = ""
    @State private var ftpError: String?

    var body: some View {
        Section("FTP") {
            TextField("FTP (watts)", text: $ftpDraft)
                .keyboardType(.numberPad)
                .onSubmit { commitFtp() }
            if let ftpError { Text(ftpError).font(.footnote).foregroundStyle(.red) }
        }

        Section("Target Mode") {
            Picker("Default mode", selection: $settings.defaultTargetMode) {
                Text("% FTP").tag(TargetMode.percentFtp)
                Text("Watts").tag(TargetMode.absoluteWatts)
            }
            .pickerStyle(.segmented)
        }

        Section("Audio") {
            Toggle("Audio cues", isOn: $settings.audioCuesEnabled)
        }
        .onAppear { ftpDraft = String(settings.ftpWatts) }
        .onChange(of: ftpDraft) { _, _ in commitFtp() }
    }

    private func commitFtp() {
        guard let value = Int(ftpDraft), AppSettings.ftpRange.contains(value) else {
            ftpError = "FTP must be between 50 and 600 watts."
            return
        }
        settings.ftpWatts = value
        ftpError = nil
    }
}
