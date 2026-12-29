import SwiftUI

/// The window of ⌘, : small, of a fixed size, only what is set once. Two panes, as Apple's own apps have them: this and
/// the keys.
struct Settings: View {
    @State private var tongues = Choice.languages
    @State private var titles = Choice.titles
    @State private var audio = Choice.audio
    @State private var quality = Choice.quality
    @State private var folder = Choice.folder
    @State private var sponsors = Choice.sponsors
    @State private var speed = Choice.speed
    @State private var picked: String?
    private static let row: CGFloat = 28
    var body: some View {
        Form {
            Section("Preferred Languages") {
                VStack(alignment: .leading, spacing: 0) {
                    List(selection: $picked) {
                        ForEach(tongues, id: \.self) { l in
                            HStack {
                                Text(Tongue.name(l))
                                Spacer()
                                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                            }.frame(height: Self.row - 8).contentShape(.rect).listRowInsets(
                                EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        }
                        .onMove { tongues.move(fromOffsets: $0, toOffset: $1) }.onDelete {
                            tongues.remove(atOffsets: $0)
                        }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, Self.row)
                    .frame(height: Self.row * CGFloat(min(6, max(1, tongues.count))) + 2).onDeleteCommand(
                        perform: remove)
                    Divider()
                    HStack(spacing: 2) {
                        Menu {
                            ForEach(others, id: \.self) { l in
                                Button(Tongue.name(l)) {
                                    tongues.append(l)
                                    picked = l
                                }
                            }
                        } label: {
                            Image(systemName: "plus").frame(width: 24, height: 22).contentShape(.rect)
                        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(
                            "Add a Language"
                        ).accessibilityLabel("Add a Language")
                        Button(action: remove) {
                            Image(systemName: "minus").frame(width: 24, height: 22).contentShape(.rect)
                        }.buttonStyle(.plain).disabled(picked == nil).help("Remove the Language").accessibilityLabel(
                            "Remove the Language")
                    }.padding(.top, 6)
                }
            }
            Section {
                Picker("Titles", selection: $titles) {
                    Text("Original").tag(false)
                    Text("Preferred Language").tag(true)
                }
                Picker("Audio", selection: $audio) {
                    Text("Original").tag(false)
                    Text("Preferred Language").tag(true)
                }
            }
            Section {
                Picker("Default Speed", selection: $speed) {
                    ForEach(Set([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, speed]).sorted(), id: \.self) {
                        Text(Player.name($0)).tag($0)
                    }
                }
                Picker("Skip Sponsors", selection: $sponsors) {
                    Text("With a Button").tag(Choice.Skipping.button)
                    Text("Automatically").tag(Choice.Skipping.itself)
                    Text("Off").tag(Choice.Skipping.off)
                }
            }
            Section {
                Picker("Download Quality", selection: $quality) { Heights() }
                LabeledContent("Download Folder") {
                    Button(
                        FileManager.default.displayName(atPath: (folder.map { URL(filePath: $0) } ?? Shelf.usual).path)
                    ) { choose() }.help((folder.map { URL(filePath: $0) } ?? Shelf.usual).path)
                }
            }
        }
        .formStyle(.grouped).scrollDisabled(true).frame(width: 440).fixedSize()
        .onChange(of: tongues) {
            Choice.languages = tongues
            for l in Library.all { for t in l.leaves { t.own.player.learn() } }
            if titles { Store.shared.reread() }
        }
        .onChange(of: titles) {
            Choice.titles = titles
            Store.shared.reread()
        }
        .onChange(of: speed) { Choice.speed = speed }.onChange(of: audio) { Choice.audio = audio }.onChange(of: quality)
        { Choice.quality = quality }
        .onChange(of: sponsors) {
            Choice.sponsors = sponsors
            for l in Library.all { for t in l.leaves { t.own.player.mark() } }
        }
    }
    private var others: [String] {
        Tongue.all.filter { !tongues.contains($0) }.sorted {
            Tongue.name($0).localizedStandardCompare(Tongue.name($1)) == .orderedAscending
        }
    }
    private func remove() {
        if let p = picked, let i = tongues.firstIndex(of: p) {
            tongues.remove(at: i)
            picked = tongues.indices.contains(i) ? tongues[i] : tongues.last
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.directoryURL = Shelf.folder
        p.prompt = "Choose"
        guard p.runModal() == .OK, let u = p.url else { return }
        folder = u == Shelf.usual ? nil : u.path
        Choice.folder = folder
    }

    private static var window: NSWindow?
    private static let general = NSHostingController(rootView: AnyView(Settings()))
    static var number: Int { window?.windowNumber ?? 0 }
    static func show(keys: Bool? = nil) {
        // Read anew each time it is opened: a terminal may have changed something since.
        if window?.isVisible == false { general.rootView = AnyView(Settings().id(UUID())) }
        let w =
            window
            ?? {
                let c = NSTabViewController()
                c.tabStyle = .toolbar
                @MainActor func pane(_ name: String, _ sign: String, _ h: NSHostingController<AnyView>) {
                    h.sizingOptions = .preferredContentSize
                    h.title = name
                    let i = NSTabViewItem(viewController: h)
                    i.label = name
                    i.image = NSImage(systemSymbolName: sign, accessibilityDescription: nil)
                    c.addTabViewItem(i)
                }
                pane("General", "gearshape", general)
                pane("Shortcuts", "keyboard", NSHostingController(rootView: AnyView(KeysPane())))
                let w = NSWindow(contentViewController: c)
                w.styleMask = [.titled, .closable]
                w.toolbarStyle = .preference
                w.isReleasedWhenClosed = false
                w.center()
                window = w
                return w
            }()
        if let keys { (w.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = keys ? 1 : 0 }
        w.makeKeyAndOrderFront(nil)
    }
}

/// The keys: what each does, by how much, and the key itself, which is pressed and then set by pressing another.
struct KeysPane: View {
    @State private var picked: UUID?
    @State private var asks = false
    private var keys: Keys { .shared }
    private var one: Shortcut? { keys.all.first { $0.id == picked } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { page in
                List(selection: $picked) {
                    ForEach(Shortcut.Act.Group.allCases, id: \.self) { g in
                        let l = keys.of(g)
                        if !l.isEmpty { Section(g.rawValue) { ForEach(l) { KeyRow(s: $0, picked: $picked) } } }
                    }
                }
                .listStyle(.inset).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 28).frame(
                    height: 420
                ).background(.quinary, in: .rect(cornerRadius: 10)).clipShape(.rect(cornerRadius: 10)).onDeleteCommand(
                    perform: remove
                )
                .onChange(of: keys.recording) { _, id in
                    if let id {
                        picked = id
                        withAnimation(Motion.move) { page.scrollTo(id) }
                    }
                }
            }
            HStack(spacing: 2) {
                Menu {
                    ForEach(Shortcut.Act.Group.allCases, id: \.self) { g in
                        Section(g.rawValue) {
                            ForEach(Shortcut.Act.allCases.filter { $0.group == g }, id: \.self) { a in
                                Button(a.name) { keys.record(keys.add(a), new: true) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "plus").frame(width: 24, height: 22).contentShape(.rect)
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Add a Shortcut")
                    .accessibilityLabel("Add a Shortcut")
                Button(action: remove) { Image(systemName: "minus").frame(width: 24, height: 22).contentShape(.rect) }
                    .buttonStyle(.plain).disabled(one == nil).help("Remove the Shortcut").accessibilityLabel(
                        "Remove the Shortcut")
                Toggle(
                    "Works in Other Apps",
                    isOn: .init(get: { one?.wide == true }, set: { if let one { keys.wide(one.id, $0) } })
                ).disabled(one?.mayBeWide != true).padding(.leading, 8)
                Spacer()
                Button("Restore Defaults…") { asks = true }.disabled(keys.all == Keys.usual)
            }
            Text(keys.refused ?? " ").font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding([.horizontal, .top], 20).padding(.bottom, 8).frame(width: 480).fixedSize()
        .alert("Restore the default shortcuts?", isPresented: $asks) {
            Button("Restore", role: .destructive) {
                keys.reset()
                picked = nil
            }
            Button("Cancel", role: .cancel) {}
        }
        .onDisappear { keys.stop() }
    }
    private func remove() {
        if let picked {
            keys.remove(picked)
            self.picked = nil
        }
    }
}

private struct KeyRow: View {
    var s: Shortcut
    @Binding var picked: UUID?
    private var keys: Keys { .shared }
    private var hears: Bool { keys.recording == s.id }
    var body: some View {
        HStack(spacing: 6) {
            Text(s.act.name)
            if let v = s.value {
                Menu {
                    ForEach(Set(s.act.amounts + [v]).sorted(), id: \.self) { a in
                        Toggle(s.act.told(a), isOn: .init(get: { a == v }, set: { _ in keys.amount(s.id, a) }))
                    }
                } label: {
                    Text(s.act.told(v)).monospacedDigit()
                }.menuStyle(.button).buttonStyle(.borderless).fixedSize().accessibilityLabel("Amount")
            }
            Spacer(minLength: 8)
            if s.wide == true {
                Image(systemName: "macwindow.on.rectangle").foregroundStyle(.secondary).help("Works in Other Apps")
                    .accessibilityLabel("Works in Other Apps")
            }
            Button {
                picked = s.id
                if hears { keys.stop() } else { keys.record(s.id) }
            } label: {
                Text(hears ? "Press Keys" : s.keys ?? "None").foregroundStyle(
                    hears || s.keys == nil ? .secondary : .primary
                ).frame(width: 96, height: 20)
                    .background(.quaternary.opacity(hears ? 1 : 0.6), in: .rect(cornerRadius: 5)).overlay {
                        if hears {
                            RoundedRectangle(cornerRadius: 5).strokeBorder(
                                Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                        }
                    }.contentShape(.rect)
            }.buttonStyle(.plain).accessibilityLabel(s.keys.map { "Key \($0)" } ?? "No Key")
        }
        .tag(s.id).listRowSeparator(.hidden)
    }
}
