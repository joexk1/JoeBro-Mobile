import SwiftUI

// MARK: - Shared helpers

/// `Optional` state doubling as "is a sheet/alert/dialog showing".
func alertBinding<T>(_ source: Binding<T?>) -> Binding<Bool> {
    Binding(get: { source.wrappedValue != nil }, set: { if !$0 { source.wrappedValue = nil } })
}

@ViewBuilder
func empty(_ symbol: String, _ title: String, _ detail: String = "") -> some View {
    VStack(spacing: 12) {
        JBEmptyState.icon(.inbox)
        Text(title).font(.jb(13)).foregroundStyle(JB.ink2)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 40)
    .listRowBackground(Color.clear)
}

/// The dot every toggleable row leads with, so "on" reads at a glance without
/// relying on the switch alone.
struct WSStatusDot: View {
    let on: Bool
    var body: some View {
        JBStatusDot(color: on ? JB.live : JB.ink3, size: 7)
            .accessibilityLabel(on ? "Enabled" : "Disabled")
    }
}

/// A switch that always has a visible tint and never inherits white.
struct WSToggle: View {
    let label: String
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        Toggle("", isOn: Binding(get: { isOn }, set: set))
            .labelsHidden()
            .toggleStyle(JBSwitchStyle())
            .sensoryFeedback(.selection, trigger: isOn)
            .accessibilityLabel(label)
    }
}

/// Picker over the three agent access levels, used by tasks, MCP and plugins.
struct WSPermissionPicker: View {
    let title: String
    @Binding var mode: String

    var body: some View {
        Picker(title, selection: $mode) {
            ForEach(WSPermissionMode.allCases) { value in
                Label(value.label, systemImage: value.symbol).tag(value.rawValue)
            }
        }
        .tint(JB.accent)
    }
}

#if DEBUG
/// Demo-only (`-JoeBroScreen models`): the grouped model list the chat picker shows, laid out open for screenshots.
struct DemoModelList: View {
    let api: JoeBroAPI
    @State private var models: [JBModelChoice] = []
    var body: some View {
        List {
            ForEach(Array(Dictionary(grouping: models, by: \.endpointName)).sorted { a, b in
                let la = a.value.first?.category == "local", lb = b.value.first?.category == "local"
                return la != lb ? la : a.key < b.key
            }, id: \.key) { group in
                Section(group.key) {
                    ForEach(group.value) { m in
                        Label { Text(m.display) } icon: { ProviderLogoView(model: m.modelID, size: 18) }
                            .listRowBackground(JB.panelFill)
                    }
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden).jbWallpaper()
        .navigationTitle("Choose model").navigationBarTitleDisplayMode(.inline)
        .task { models = (try? await api.models()) ?? [] }
    }
}
#endif
