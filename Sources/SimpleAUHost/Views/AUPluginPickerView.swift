import SwiftUI
import CAudioCore

public struct AUPluginPickerView: View {
    public let plugins: [AUPluginDescriptor]
    public let onSelectBuiltIn: (BuiltInDSPType) -> Void
    public let onSelect: (AUPluginDescriptor) -> Void

    @State private var searchText: String = ""

    private let builtIns: [(type: BuiltInDSPType, name: String, subtitle: String, icon: String)] = [
        (.denoiser, "Denoiser", "5-band LR4 downward expander", "waveform.badge.minus"),
        (.dynamicEQ, "Dynamic EQ", "4-band parametric + dynamic", "slider.vertical.3"),
        (.busCompressor, "Bus Compressor", "Dual-stage Peak + RMS", "gauge.with.dots.needle.33percent"),
        (.monoUtility, "Mono Utility", "Mono, M/S, width & bass mono", "circle.lefthalf.filled")
    ]

    public init(
        plugins: [AUPluginDescriptor],
        onSelectBuiltIn: @escaping (BuiltInDSPType) -> Void,
        onSelect: @escaping (AUPluginDescriptor) -> Void
    ) {
        self.plugins = plugins
        self.onSelectBuiltIn = onSelectBuiltIn
        self.onSelect = onSelect
    }

    private var filteredBuiltIns: [(type: BuiltInDSPType, name: String, subtitle: String, icon: String)] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return builtIns }
        return builtIns.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) ||
            $0.subtitle.localizedCaseInsensitiveContains(trimmed) ||
            "built-in".localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var groupedPlugins: [(manufacturer: String, items: [AUPluginDescriptor])] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty
            ? plugins
            : plugins.filter {
                $0.name.localizedCaseInsensitiveContains(trimmed) ||
                $0.manufacturerName.localizedCaseInsensitiveContains(trimmed)
            }

        let dict = Dictionary(grouping: filtered) { $0.manufacturerName.isEmpty ? "Other" : $0.manufacturerName }
        return dict.keys
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { key in (manufacturer: key, items: dict[key] ?? []) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                    .font(.system(size: 12))
                TextField("Search Built-In & Audio Units...", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.secondary)
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(Color.black.opacity(0.25))

            Divider()

            if filteredBuiltIns.isEmpty && groupedPlugins.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.title2)
                        .foregroundColor(.secondary)
                    Text("No matching plugins")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if !filteredBuiltIns.isEmpty {
                            Section {
                                ForEach(filteredBuiltIns, id: \.type) { item in
                                    Button {
                                        onSelectBuiltIn(item.type)
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: item.icon)
                                                .font(.system(size: 11))
                                                .foregroundColor(.cyan)
                                                .frame(width: 16)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(item.name)
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundColor(.primary)
                                                Text(item.subtitle)
                                                    .font(.system(size: 9))
                                                    .foregroundColor(.secondary)
                                            }
                                            Spacer()
                                            Text("DSP")
                                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                                .foregroundColor(.cyan)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 2)
                                                .background(Color.cyan.opacity(0.14))
                                                .cornerRadius(3)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            } header: {
                                Text("BUILT-IN DSP")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.cyan)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(NSColor.windowBackgroundColor))
                            }
                        }

                        ForEach(groupedPlugins, id: \.manufacturer) { group in
                            Section {
                                ForEach(group.items) { plugin in
                                    Button {
                                        onSelect(plugin)
                                    } label: {
                                        HStack {
                                            Text(plugin.name)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundColor(.primary)
                                            Spacer()
                                            Text(plugin.versionString)
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundColor(.secondary)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            } header: {
                                Text(group.manufacturer.uppercased())
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(NSColor.windowBackgroundColor))
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 310, height: 390)
    }
}
