import SwiftUI

/// Saves photos and descriptions of the selected region's animals before a trip.
struct OfflinePackView: View {
    enum Scope: Hashable { case common, all }

    @Environment(RegionCatalog.self) private var catalog
    @Environment(OfflineDownloader.self) private var downloader
    @Environment(\.dismiss) private var dismiss
    @State private var scope = Scope.common
    @AppStorage("offlineLargePhotos") private var includeLargePhotos = true
    @State private var savedCount: Int?

    /// "Most observed" covers the animals a visitor is likely to meet.
    private static let commonCount = 500

    private var animals: [Animal] {
        scope == .all ? catalog.animals : Array(catalog.animals.prefix(Self.commonCount))
    }

    private var estimatedBytes: Int64 {
        let perAnimal = OfflineDownloader.detailsBytes + OfflineDownloader.thumbnailBytes
            + (includeLargePhotos ? OfflineDownloader.largePhotoBytes : 0)
        return Int64(animals.count) * perAnimal
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Save photos and descriptions of the animals in \(catalog.displayName), so they show without a connection on safari. Animal lists, range maps and characteristics always work offline.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if downloader.isRunning {
                    progressSection
                } else {
                    optionsSection
                    resultSection
                    Section {
                        Button {
                            downloader.start(animals: animals, includeLargePhotos: includeLargePhotos,
                                             regionName: catalog.displayName)
                        } label: {
                            Label("Download \(animals.count) Animals", systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(animals.isEmpty)
                    } footer: {
                        Text("Keep Animal Guide open while it downloads; the screen stays on until it is done. Downloaded photos can be deleted in Settings.")
                    }
                }
            }
            .navigationTitle("Download for Offline Use")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: scope) {
                savedCount = nil
                let ids = animals.map(\.id)
                savedCount = await Task.detached { OfflineDownloader.savedCount(of: ids) }.value
            }
            .onChange(of: downloader.phase) {
                guard !downloader.isRunning else { return }
                let ids = animals.map(\.id)
                Task { savedCount = await Task.detached { OfflineDownloader.savedCount(of: ids) }.value }
            }
        }
    }

    private var optionsSection: some View {
        Section {
            Picker("Animals", selection: $scope) {
                if catalog.animals.count > Self.commonCount {
                    Text("\(Self.commonCount) most observed").tag(Scope.common)
                }
                Text("All \(catalog.animals.count) animals").tag(Scope.all)
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Toggle("Large photos for animal pages", isOn: $includeLargePhotos)
            LabeledContent("Estimated size", value: estimatedBytes.formatted(.byteCount(style: .file)))
            LabeledContent("Already saved") {
                if let savedCount {
                    Text("\(savedCount) of \(animals.count)")
                } else {
                    ProgressView()
                }
            }
        } header: {
            Text("Animals")
        }
        .onAppear {
            if catalog.animals.count <= Self.commonCount { scope = .all }
        }
    }

    @ViewBuilder
    private var resultSection: some View {
        switch downloader.phase {
        case .finished(let saved, let failed):
            Section {
                Label("Saved \(saved) animals of \(downloader.regionName).", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if failed > 0 {
                    Text("\(failed) could not be loaded. Try again with a better connection.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        case .cancelled:
            Section {
                Label("Download stopped. Animals saved so far stay on the device.", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
            }
        case .idle, .running:
            EmptyView()
        }
    }

    private var progressSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Downloading \(downloader.regionName)…")
                    .font(.headline)
                ProgressView(value: downloader.fraction)
                    .tint(.green)
                Text("\(downloader.completed) of \(downloader.total) animals")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            Button("Stop Download", role: .destructive) { downloader.cancel() }
        } footer: {
            Text("You can close this screen; the download continues while Animal Guide is open.")
        }
    }
}
