import SwiftUI

/// Source selector for the Movies and TV Shows tabs. Server libraries and IPTV VOD remain
/// separate catalogs; changing the source never merges their identifiers or data.
struct MediaCatalogSourceView: View {
    let title: String
    let kind: MediaKind
    let model: AppViewModel
    @Bindable var iptv: IPTVService

    @State private var selection: CatalogSource?

    private var vodProviders: [IPTVProvider] {
        iptv.providers.filter { $0.kind == .xtream }
    }

    private var sources: [CatalogSource] {
        var result: [CatalogSource] = []
        if model.libraryService.isAuthenticated { result.append(.server) }
        result += vodProviders.map { .iptv($0.id) }
        return result
    }

    private var selectedProvider: IPTVProvider? {
        guard case .iptv(let id) = selection else { return nil }
        return vodProviders.first { $0.id == id }
    }

    var body: some View {
        VStack(spacing: 0) {
            if sources.count > 1 {
                sourcePicker
            }

            switch selection {
            case .some(.server) where model.libraryService.isAuthenticated:
                MediaGridView(title: title, kind: kind, service: model.libraryService)
            case .some(.iptv(let providerID)) where vodProviders.contains(where: { $0.id == providerID }):
                IPTVVODBrowseView(service: iptv, kind: kind == .movie ? .movie : .series,
                                  providerID: providerID)
                    .id("\(kind.rawValue)-\(providerID.uuidString)")
            default:
                noSourceContent
            }
        }
        .background(AppPalette.background)
        .task(id: sourceSignature) {
            if let selection, sources.contains(selection) { return }
            if model.libraryService.isAuthenticated {
                selection = .server
            } else if let preferred = vodProviders.first(where: { $0.id == iptv.selectedProviderID }) ?? vodProviders.first {
                selection = .iptv(preferred.id)
            } else {
                selection = nil
            }
        }
        .onChange(of: model.serviceGeneration) { _, _ in
            if model.libraryService.isAuthenticated { selection = .server }
        }
    }

    private var sourceSignature: String {
        let ids = vodProviders.map { $0.id.uuidString }.joined(separator: ",")
        return "\(model.libraryService.isAuthenticated)|\(model.serviceGeneration)|\(ids)"
    }

    private var sourcePicker: some View {
        Menu {
            if model.libraryService.isAuthenticated {
                Button {
                    selection = .server
                } label: {
                    Label(model.activeConnection?.displayName ?? "Media server", systemImage: "server.rack")
                }
            }
            if !vodProviders.isEmpty {
                Section("IPTV VOD") {
                    ForEach(vodProviders) { provider in
                        Button {
                            selection = .iptv(provider.id)
                        } label: {
                            if selectedProvider?.id == provider.id {
                                Label(provider.name, systemImage: "checkmark")
                            } else {
                                Text(provider.name)
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.2.swap")
                Text(selectedProvider?.name ?? model.activeConnection?.displayName ?? "Choose source")
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(AppPalette.surface, in: Capsule())
            .overlay(Capsule().stroke(KyroTheme.surfaceBorder))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    @ViewBuilder private var noSourceContent: some View {
        VStack(spacing: 16) {
            EmptyState(title: "Choose a source", message: "Connect a media server or add an Xtream IPTV provider to browse \(title.lowercased()).", icon: "rectangle.stack")
            Button("Connect a media server") { model.isPresentingSourcePicker = true }
                .buttonStyle(.borderedProminent)
            Button("Set up IPTV") { model.selectedTab = .live }
                .buttonStyle(.bordered)
        }
        .padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private enum CatalogSource: Hashable {
    case server
    case iptv(UUID)
}
