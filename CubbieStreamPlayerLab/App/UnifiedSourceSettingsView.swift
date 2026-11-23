import SwiftUI

/// Additive preferences surface. The lead owns presenting this view from app settings.
struct UnifiedSourceSettingsView: View {
    @Bindable var model: UnifiedSourceSettingsModel
    let providers: [(id: UnifiedProviderID, name: String)]

    var body: some View {
        Form {
            Section("Source selection") {
                Picker("Mode", selection: $model.preferences.mode) {
                    Text("Ask Every Time").tag(UnifiedSourceMode.ask)
                    Text("Preferred Source").tag(UnifiedSourceMode.preferred)
                    Text("Smart Auto").tag(UnifiedSourceMode.smartAuto)
                }
                if model.preferences.mode == .preferred {
                    providerPicker("Preferred", selection: $model.preferences.preferredProviderID)
                    Toggle("Automatically use a fallback source", isOn: $model.preferences.allowsFallback)
                }
                providerPicker("Fallback", selection: $model.preferences.fallbackProviderID)
            }
            Section {
                Picker("Priority", selection: $model.preferences.priority) {
                    Text("Quality").tag(UnifiedSourcePriority.quality)
                    Text("Compatibility").tag(UnifiedSourcePriority.compatibility)
                    Text("Data saving").tag(UnifiedSourcePriority.dataSaving)
                }
            } header: {
                Text("Smart Auto priority")
            } footer: {
                Text("Smart Auto uses only source capabilities and stream details reported by providers. Unknown details do not affect the choice.")
            }
        }
        .navigationTitle("Playback Sources")
    }

    private func providerPicker(_ title: String, selection: Binding<UnifiedProviderID?>) -> some View {
        Picker(title, selection: selection) {
            Text("None").tag(UnifiedProviderID?.none)
            ForEach(providers, id: \.id) { provider in
                Text(provider.name).tag(Optional(provider.id))
            }
        }
    }
}
