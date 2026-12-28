import SwiftUI

/// The window of ⌘, : small, of a fixed size, only what is set once.
struct Settings: View {
    @State private var tongues = Choice.languages
    @State private var titles = Choice.titles
    @State private var audio = Choice.audio
    @State private var quality = Choice.quality
    @State private var folder = Choice.folder
    @State private var sponsors = Choice.sponsors
    @State private var picked: String?
    private static let row: CGFloat = 28
    var body: some View {
        Form {
            Section("Preferred Languages") {
                VStack(alignment: .leading, spacing: 0) {
                    List(selection: $picked) {
                        ForEach(tongues, id: \.self) { l in HStack { Text(Tongue.name(l)); Spacer(); Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary) }.frame(height: Self.row - 8).contentShape(.rect).listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)) }
                            .onMove { tongues.move(fromOffsets: $0, toOffset: $1) }.onDelete { tongues.remove(atOffsets: $0) }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, Self.row).frame(height: Self.row * CGFloat(min(6, max(1, tongues.count))) + 2).onDeleteCommand(perform: remove)
                    Divider()
                    HStack(spacing: 2) {
                        Menu { ForEach(others, id: \.self) { l in Button(Tongue.name(l)) { tongues.append(l); picked = l } } } label: { Image(systemName: "plus").frame(width: 24, height: 22).contentShape(.rect) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Add a Language").accessibilityLabel("Add a Language")
                        Button(action: remove) { Image(systemName: "minus").frame(width: 24, height: 22).contentShape(.rect) }.buttonStyle(.plain).disabled(picked == nil).help("Remove the Language").accessibilityLabel("Remove the Language")
                    }.padding(.top, 6)
                }
            }
            Section {
                Picker("Titles", selection: $titles) { Text("Original").tag(false); Text("Preferred Language").tag(true) }
                Picker("Audio", selection: $audio) { Text("Original").tag(false); Text("Preferred Language").tag(true) }
            }
            Section { Picker("Skip Sponsors", selection: $sponsors) { Text("With a Button").tag(Choice.Skipping.button); Text("Automatically").tag(Choice.Skipping.itself); Text("Off").tag(Choice.Skipping.off) } }
            Section {
                Picker("Download Quality", selection: $quality) { Heights() }
                LabeledContent("Download Folder") { Button(FileManager.default.displayName(atPath: (folder.map { URL(filePath: $0) } ?? Shelf.usual).path)) { choose() }.help((folder.map { URL(filePath: $0) } ?? Shelf.usual).path) }
            }
        }
        .formStyle(.grouped).scrollDisabled(true).frame(width: 440).fixedSize()
        .onChange(of: tongues) { Choice.languages = tongues; for l in Library.all { for t in l.leaves { t.own.player.learn() } }; if titles { Store.shared.reread() } }
        .onChange(of: titles) { Choice.titles = titles; Store.shared.reread() }
        .onChange(of: audio) { Choice.audio = audio }.onChange(of: quality) { Choice.quality = quality }
        .onChange(of: sponsors) { Choice.sponsors = sponsors; for l in Library.all { for t in l.leaves { t.own.player.mark() } } }
    }
    private var others: [String] { Tongue.all.filter { !tongues.contains($0) }.sorted { Tongue.name($0).localizedStandardCompare(Tongue.name($1)) == .orderedAscending } }
    private func remove() { if let p = picked, let i = tongues.firstIndex(of: p) { tongues.remove(at: i); picked = tongues.indices.contains(i) ? tongues[i] : tongues.last } }

    private func choose() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.directoryURL = Shelf.folder; p.prompt = "Choose"
        guard p.runModal() == .OK, let u = p.url else { return }; folder = u == Shelf.usual ? nil : u.path; Choice.folder = folder
    }

    private static var window: NSWindow?
    static func show() {
        let w = window ?? { let w = NSWindow(contentViewController: NSHostingController(rootView: Settings())); w.styleMask = [.titled, .closable]; w.title = "Settings"; w.isReleasedWhenClosed = false; w.center(); window = w; return w }()
        w.makeKeyAndOrderFront(nil)
    }
}
