import SwiftUI
import UniformTypeIdentifiers

@main
struct BatchClassifyApp: App {
    @State private var model = BatchModel()
    @State private var isImporting = false

    var body: some Scene {
        Window("Batch Classify", id: "main") {
            ContentView(model: model, isImporting: $isImporting)
                .frame(minWidth: 960, minHeight: 600)
                .task {
                    // `open -a "Batch Classify" --args --add photo.nef folder/ …`
                    let arguments = CommandLine.arguments
                    if let index = arguments.firstIndex(of: "--add") {
                        model.add(arguments[(index + 1)...].map { URL(fileURLWithPath: $0) })
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Photos…") { isImporting = true }
                    .keyboardShortcut("o")
            }
        }
    }
}

struct ContentView: View {
    @Bindable var model: BatchModel
    @Binding var isImporting: Bool
    @State private var page: Page = .photos
    @State private var selection: Set<BatchItem.ID> = []
    @State private var isTargeted = false

    enum Page: Hashable { case photos, review }

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(model: model)
                .navigationSplitViewColumnWidth(min: 260, ideal: 290, max: 360)
        } detail: {
            Group {
                switch page {
                case .photos: photoList
                case .review: ReviewView(model: model)
                }
            }
            .safeAreaInset(edge: .bottom) { statusBar }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Page", selection: $page) {
                    Text("Photos").tag(Page.photos)
                    Text(model.reviewQueue.isEmpty ? "Review" : "Review (\(model.reviewQueue.count))")
                        .tag(Page.review)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItemGroup {
                Button("Add Photos…", systemImage: "plus") { isImporting = true }
                if model.isRunning {
                    Button("Stop", systemImage: "stop.fill") { model.stop() }
                } else {
                    Button("Start", systemImage: "play.fill") { model.start() }
                        .disabled(model.waitingCount == 0)
                }
                Button("Clear List", systemImage: "trash") { model.clear(); selection = [] }
                    .disabled(model.items.isEmpty)
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.image, .rawImage, .folder],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.add(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return !urls.isEmpty
        } isTargeted: { isTargeted = $0 }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var photoList: some View {
        if model.items.isEmpty {
            ContentUnavailableView {
                Label("Drop Photos Here", systemImage: "photo.stack")
            } description: {
                Text("JPEG, TIFF, PNG, HEIC and raw files (NEF, CR3, ARW, DNG …), or whole folders. The date and GPS position in each photo help the identification.")
            } actions: {
                Button("Add Photos…") { isImporting = true }
            }
        } else {
            PhotoTable(model: model, selection: $selection) { page = .review }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            if model.isRunning {
                ProgressView(value: Double(model.doneCount), total: Double(max(model.items.count, 1)))
                    .frame(width: 160)
            }
            Text("\(model.items.count) photos · \(model.writtenCount) written · \(model.reviewQueue.count) to review")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

// MARK: Settings

struct SettingsSidebar: View {
    @Bindable var model: BatchModel

    var body: some View {
        Form {
            Section("Identify") {
                Picker("Look for", selection: $model.mode) {
                    ForEach(SearchMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Skip photos without animals or plants", isOn: $model.requireSubject)
                    .help("A quick check with Apple's Vision framework before the species are looked up.")
            }
            Section {
                Picker("Mode", selection: $model.workflow) {
                    ForEach(Workflow.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                if model.workflow == .automatic {
                    LabeledContent("Probability at least") {
                        Text(model.threshold, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                    }
                    Slider(value: $model.threshold, in: 0.5...0.99, step: 0.01)
                }
            } header: {
                Text("Write")
            } footer: {
                Text(model.workflow == .automatic
                     ? "Names are written when the best suggestion reaches the probability. The others wait in Review."
                     : "Every photo waits in Review: accept or pick a suggestion, or skip it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Names in", selection: $model.languageCode) {
                    ForEach(ContentLanguage.catalogLanguages.sorted(), id: \.self) { code in
                        Text(Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
                    }
                }
                Toggle("Title", isOn: $model.writeTitle)
                Toggle("Description", isOn: $model.writeDescription)
                Toggle("Keywords", isOn: $model.writeKeywords)
                Picker("If there's text already", selection: $model.existingText) {
                    ForEach(PhotoMetadata.ExistingText.allCases) { Text($0.title).tag($0) }
                }
                Toggle("XMP sidecars for raw files", isOn: $model.rawSidecars)
            } header: {
                Text("Metadata")
            } footer: {
                Text(model.rawSidecars
                     ? "Written as “Common name (Latin name)” into the photo’s XMP and IPTC; the image itself is not changed. Raw files such as NEF stay as they are and get an XMP sidecar next to them (name.xmp)."
                     : "Written as “Common name (Latin name)” into the photo’s XMP and IPTC; the image itself is not changed. Raw files such as NEF get it in their own XMP; an XMP sidecar that’s there already is updated too, as Lightroom reads that one.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Photo list

struct PhotoTable: View {
    let model: BatchModel
    @Binding var selection: Set<BatchItem.ID>
    /// Shows the Review page.
    var onReview: () -> Void = {}

    var body: some View {
        Table(model.items, selection: $selection) {
            TableColumn("") { item in
                Group {
                    if let thumbnail = item.thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .frame(width: 44, height: 32)
                .clipShape(.rect(cornerRadius: 3))
            }
            .width(48)
            TableColumn("File") { item in
                Text(item.url.lastPathComponent).help(item.url.path(percentEncoded: false))
            }
            .width(min: 120, ideal: 170)
            TableColumn("Date") { item in
                if let date = item.info?.date {
                    Text(date, format: .dateTime.year().month().day().hour().minute())
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .width(min: 90, ideal: 130)
            TableColumn("GPS") { item in
                if let point = item.info?.point {
                    Image(systemName: "location.fill").help(point.formatted)
                } else if item.info != nil {
                    Image(systemName: "location.slash").foregroundStyle(.tertiary).help("No position")
                }
            }
            .width(36)
            TableColumn("Species") { item in
                if let candidate = item.selected {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(candidate.commonName ?? candidate.scientificName)
                        if candidate.commonName != nil {
                            Text(candidate.scientificName).italic().font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .width(min: 140, ideal: 200)
            TableColumn("Probability") { item in
                if let candidate = item.selected {
                    Text(candidate.probability, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .foregroundStyle(candidate.probability >= model.threshold ? .primary : .secondary)
                }
            }
            .width(70)
            TableColumn("Status") { item in
                StatusLabel(item: item)
            }
            .width(min: 120, ideal: 170)
        }
        .contextMenu(forSelectionType: BatchItem.ID.self) { ids in
            let chosen = model.items.filter { ids.contains($0.id) }
            Button("Accept Suggestion") { chosen.filter(\.status.isReviewable).forEach(model.accept) }
                .disabled(!chosen.contains { $0.status.isReviewable })
            Button("Skip") { chosen.forEach(model.skip) }
            Button("Review and Compare") { model.review(ids); onReview() }
                .disabled(!chosen.contains { !$0.candidates.isEmpty })
            Button("Identify Again") { model.retry(ids) }
            Divider()
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(chosen.map { $0.writtenTo ?? $0.url })
            }
            Button("Remove from List") { model.remove(ids); selection.subtract(ids) }
        }
        .onDeleteCommand { model.remove(selection); selection = [] }
    }
}

struct StatusLabel: View {
    let item: BatchItem

    var body: some View {
        switch item.status {
        case .working, .writing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(item.status.title)
            }
        case .written:
            Label(item.writtenTo.map { $0 == item.url ? "Written" : "Written to \($0.lastPathComponent)" } ?? "Written",
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label("Error", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .help(message)
        case .uncertain, .needsReview:
            Label(item.status.title, systemImage: "questionmark.circle").foregroundStyle(.orange)
        default:
            Text(item.status.title).foregroundStyle(.secondary)
        }
    }
}
