import SwiftUI
import PeachyCore

/// Keys, screen, JIT, the renderer, and one section per installed core.
///
/// The core sections are built from `CoreSettingCatalog`, so a core that adds a
/// setting appears here without a change to this screen.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var jit = JIT.status()
    @State private var landscapeOnly = AppOrientation.isLandscapeOnly

    var body: some View {
        NavigationStack {
            Form {
                keysSection
                screenSection
                jitSection
                rendererSection

                ForEach(CoreRegistry.shared.all, id: \.identifier) { core in
                    coreSection(core)
                }

                coresSection
                librarySection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.saveKeys(text)
                        dismiss()
                    }
                }
            }
            .onAppear {
                text = model.keysText
            }
        }
    }

    // MARK: - Sections

    private var keysSection: some View {
        Section {
            TextEditor(text: $text)
                .font(.caption.monospaced())
                .frame(minHeight: 200)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        } header: {
            Text("Keys")
        } footer: {
            Text("""
            Paste the contents of your own prod.keys and title.keys here. \
            PeachyEmu does not ship keys and never downloads them. \
            \(model.keys.summary)
            """)
        }
    }

    private var screenSection: some View {
        Section {
            Toggle("Landscape only", isOn: $landscapeOnly)
                .onChange(of: landscapeOnly) {
                    AppOrientation.isLandscapeOnly = landscapeOnly
                }
        } header: {
            Text("Screen")
        } footer: {
            Text("""
            With this off, the app turns with the phone. With it on, the app stays in \
            landscape, which is what most games want.
            """)
        }
    }

    private var jitSection: some View {
        Section {
            LabeledContent("Status") {
                Text(jit.title)
                    .foregroundStyle(jit.canTranslate ? .green : .orange)
            }

            Text(jit.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button("Check again") {
                jit = JIT.status(recheck: true)
            }

            if !jit.canTranslate {
                Text("""
                Without JIT, a core must run guest code through the hypervisor. \
                MeloNX has that path; it is slower than translated code.
                """)
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        } header: {
            Text("Just-in-time")
        }
    }

    private var rendererSection: some View {
        Section("Renderer") {
            LabeledContent("Graphics API", value: "Metal")
            LabeledContent("MoltenVK", value: "not used")
            LabeledContent("Upscaling", value: "MetalFX spatial")
        }
    }

    private func coreSection(_ core: CoreDescriptor) -> some View {
        Section {
            ForEach(CoreSettingCatalog.settings(for: core.identifier)) { setting in
                CoreSettingRow(
                    setting: setting,
                    value: model.setting(core: core.identifier, id: setting.id) ?? setting.defaultValue
                ) { value in
                    model.setSetting(value, core: core.identifier, id: setting.id)
                }
            }
        } header: {
            Text(core.displayName)
        } footer: {
            Text(core.families.map(\.displayName).sorted().joined(separator: ", "))
        }
    }

    private var coresSection: some View {
        Section {
            if model.installedCores.isEmpty {
                Text("None installed. Put a core framework in the folder below, then tap Reload.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.installedCores, id: \.self) { identifier in
                    LabeledContent(identifier, value: "loaded")
                }
            }

            Text(model.coresFolderPath)
                .font(.caption.monospaced())
                .textSelection(.enabled)

            Button("Reload cores") {
                model.reloadCores()
            }
        } header: {
            Text("Cores")
        } footer: {
            Text("""
            A core is a framework, for example PeachyMeloNX.framework. Copy it into \
            the folder above with the Files app. A framework in the app bundle wins.
            """)
        }
    }

    private var librarySection: some View {
        Section("Library") {
            Text(model.libraryPath)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }
}

/// One setting, in the shape its catalog entry asks for.
private struct CoreSettingRow: View {
    let setting: CoreSettingDescriptor
    let value: CoreSettingValue
    let onChange: (CoreSettingValue) -> Void

    var body: some View {
        switch setting.kind {
        case .toggle:
            Toggle(isOn: Binding(
                get: { value.boolValue },
                set: { onChange(.toggle($0)) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(setting.title)
                    if !setting.detail.isEmpty {
                        Text(setting.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

        case .slider(let minimum, let maximum, let step):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(setting.title)
                    Spacer()
                    Text(String(format: "%.2f×", value.doubleValue))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Slider(
                    value: Binding(
                        get: { min(max(value.doubleValue, minimum), maximum) },
                        set: { onChange(.number($0)) }
                    ),
                    in: minimum...maximum,
                    step: step
                )

                if !setting.detail.isEmpty {
                    Text(setting.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

        case .choice(let choices):
            Picker(selection: Binding(
                get: { value.stringValue },
                set: { onChange(.choice($0)) }
            )) {
                ForEach(choices, id: \.self) { choice in
                    Text(label(for: choice)).tag(choice)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(setting.title)
                    if !setting.detail.isEmpty {
                        Text(setting.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// "0" as a frame cap means no cap, which is easier to read than "0".
    private func label(for choice: String) -> String {
        setting.id == "frameCap" && choice == "0" ? "Unlimited" : choice.capitalized
    }
}
