import EyelineCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 420)
        } detail: {
            DetailView(model: model, engine: model.engine)
                .inspector(isPresented: $model.prefs.inspectorVisible) {
                    InspectorView(model: model)
                        .inspectorColumnWidth(min: 290, ideal: 304, max: 380)
                }
        }
        .toolbar { toolbar }
        .navigationTitle(model.hasDocument ? model.displayTitle : "Eyeline")
        .navigationSubtitle(model.document.metadata.section ?? "")
        // Wide enough for sidebar, script and inspector side by side: the columns do not
        // give way to each other below this.
        .frame(minWidth: model.prefs.inspectorVisible ? 1280 : 980, minHeight: 560)
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls: urls)
            return !urls.isEmpty
        }
        .sheet(isPresented: $model.showingShortcuts) {
            ShortcutsSheet(model: model)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {
                Button("Open Folder…", systemImage: "folder") { model.chooseFolder() }
                Button("Open File…", systemImage: "doc.text") { model.chooseFile() }
                Button("Open Sample Script", systemImage: "sparkles") { model.openSample() }
            } label: {
                Label("Open", systemImage: "folder.badge.plus")
            }
            .help("Open a folder of scripts or a single file")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Prompter mode", selection: $model.prefs.mode) {
                ForEach(PrompterMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .help("Where the prompter appears")

            Button {
                model.togglePrompter()
            } label: {
                Label(model.prompterVisible ? "Hide Prompter" : "Show Prompter",
                      systemImage: model.prompterVisible ? "eye.slash" : "eye")
            }
            .help(model.prompterVisible ? "Hide the prompter (⌘P)" : "Show the prompter (⌘P)")
            .disabled(!model.hasDocument)
        }

        // Its own piece of toolbar glass, apart from the prompter controls.
        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            Button {
                model.prefs.inspectorVisible.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help("Show or hide the controls")
        }
    }
}

// MARK: Sidebar

struct SidebarView: View {
    @ObservedObject var model: AppModel

    private var selection: Binding<String?> {
        Binding(
            get: { model.currentURL?.path },
            set: { path in
                if let path, path != model.currentURL?.path {
                    model.openFile(URL(fileURLWithPath: path))
                }
            })
    }

    private var looseRecents: [URL] {
        let inLibrary = Set(model.allItems.map(\.url.path))
        return model.recentURLs.filter { !inLibrary.contains($0.path) && FileManager.default.fileExists(atPath: $0.path) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: model.currentURL) { _, url in
                    // Next/previous lesson can select a row that is scrolled out of sight.
                    if let url { withAnimation { proxy.scrollTo(url.path) } }
                }
                .onAppear {
                    if let url = model.currentURL { proxy.scrollTo(url.path, anchor: .center) }
                }
        }
    }

    private var list: some View {
        List(selection: selection) {
            ForEach(model.filteredSections) { section in
                Section(section.title) {
                    ForEach(section.items) { item in
                        LessonRow(item: item, recorded: model.isRecorded(item.url))
                            .tag(item.id)
                            .id(item.id)
                            .contextMenu {
                                Button(model.isRecorded(item.url) ? "Mark as Not Recorded" : "Mark as Recorded") {
                                    model.toggleRecorded(item.url)
                                }
                                Button("Show in Finder") { model.revealInFinder(item.url) }
                            }
                    }
                }
            }
            if !looseRecents.isEmpty, model.searchText.isEmpty {
                Section("Recent files") {
                    ForEach(looseRecents, id: \.path) { url in
                        Label(url.deletingPathExtension().lastPathComponent == "notes"
                              ? url.deletingLastPathComponent().lastPathComponent
                              : url.deletingPathExtension().lastPathComponent,
                              systemImage: "doc.text")
                            .padding(.vertical, 6)
                            .padding(.horizontal, 2)
                            .tag(url.path)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // Rows, headers and the search field keep clear of the column edges.
        .safeAreaPadding(.horizontal, 6)
        .searchable(text: $model.searchText, placement: .sidebar, prompt: "Search lessons")
        .overlay {
            if model.sections.isEmpty, looseRecents.isEmpty {
                // The detail pane carries the real call to action; this is only a signpost.
                Text("Lessons appear here once you open a folder.")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(32)
            } else if !model.searchText.isEmpty, model.filteredSections.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.allItems.isEmpty {
                LibraryFooter(model: model)
            }
        }
    }
}

struct LessonRow: View {
    let item: LessonItem
    let recorded: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let number = item.numberLabel {
                Text(number)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 32, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .lineLimit(2)
                    .foregroundStyle(recorded ? .secondary : .primary)
                if let duration = item.duration {
                    Text(duration)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 6)
            if recorded {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Theme.recorded)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.numberLabel, item.title, item.duration, recorded ? "recorded" : "not recorded"]
            .compactMap { $0 }.joined(separator: ", "))
    }
}

struct LibraryFooter: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let total = model.allItems.count
        let done = model.recordedCount
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(done) of \(total) recorded")
                    .font(.caption.weight(.medium))
                Spacer()
                Menu {
                    Button("Change Folder…") { model.chooseFolder() }
                    Button("Rescan") { model.rescanLibrary() }
                    if let root = model.libraryRootURL {
                        Button("Show in Finder") { model.revealInFinder(root) }
                    }
                    Divider()
                    Button("Close Folder") { model.closeLibrary() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Folder options")
            }
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .tint(Theme.recorded)
                .accessibilityLabel("Lessons recorded")
            if let root = model.libraryRootURL {
                Text(root.lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .background(.bar)
    }
}
