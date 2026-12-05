import SwiftUI
import UniformTypeIdentifiers

/// The settings window: a row of tabs along the top, as in most Mac apps that live in the menu bar, and one
/// short page under it. Each page leads with what most people change; the rest waits behind "More options".
struct MainView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            TabStrip(selection: Binding(get: { state.pane }, set: { state.pane = $0 }))
            Divider()
            Group {
                switch state.pane {
                case .overview: GeneralPane(state: state)
                case .typing: TypingPane(state: state)
                case .style: StylePane(state: state)
                case .shortcuts: ShortcutsPane(state: state)
                case .apps: AppsPane(state: state)
                case .privacy: PrivacyPane(state: state)
                }
            }
            // Each page is as tall as what is on it, and the window follows (see `AppDelegate.showWindow`), so
            // nothing needs scrolling. Only a page taller than the screen (a very long list of apps) scrolls.
            .scrollDisabled(fitsScreen)
            .fixedSize(horizontal: false, vertical: fitsScreen)
            .frame(maxHeight: Self.tallest)
        }
        .frame(width: Self.width)
        .ignoresSafeArea(.container, edges: .top)
    }

    /// Whether the page can be shown whole; only the list of apps can grow past the screen.
    private var fitsScreen: Bool { state.pane != .apps || state.settings.excluded.count < 12 }

    static let width: CGFloat = 580
    static let height: CGFloat = 520
    /// The most the window grows to: the screen's height, less the menu bar and the Dock.
    static var tallest: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 60 }
}

/// The tabs: a symbol over a word, the chosen one tinted. Sits in the title bar, under the window buttons.
private struct TabStrip: View {
    @Binding var selection: Pane

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Pane.allCases) { pane in
                let chosen = pane == selection
                Button { selection = pane } label: {
                    VStack(spacing: 3) {
                        Image(systemName: pane.symbol)
                            .font(.system(size: 17, weight: .regular))
                            .frame(height: 20)
                        Text(pane.title).font(.system(size: 11, weight: chosen ? .semibold : .regular))
                    }
                    .frame(width: 74, height: 46)
                    .foregroundStyle(chosen ? Color.accentColor : Color.secondary)
                    .background(RoundedRectangle(cornerRadius: 8).fill(chosen ? Color.primary.opacity(0.07) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()   // the tint already shows which tab is chosen
                .accessibilityLabel(pane.title)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(.top, 30)       // below the close, minimise and zoom buttons
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }
}

// MARK: - Shared pieces

/// A small grey note under a group, aligned with the rows above it.
struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
    }
}

/// A coloured tile with a symbol, the way System Settings marks each row, so a row can be found by its look.
struct Tile: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient))
            .accessibilityHidden(true)
    }
}

/// A row's title, with an optional example underneath in grey.
private struct RowLabel: View {
    let symbol: String
    let color: Color
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 10) {
            Tile(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A switch with a tile, a title and an optional one-line example.
private struct SwitchRow: View {
    let symbol: String
    let color: Color
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            RowLabel(symbol: symbol, color: color, title: title, detail: detail)
        }
        .toggleStyle(.switch)
    }
}

/// Shown at the top of the other pages until Sandalphon is allowed to see typing, since until then they do nothing.
struct SetupBanner: View {
    @ObservedObject var state: AppState

    var body: some View {
        if !state.trusted {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not correcting yet").fontWeight(.medium)
                        Text("Sandalphon needs one permission first.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button("Finish Setup") { state.pane = .overview }
                        .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 2)
            }
        }
    }
}

/// Keys drawn as keycaps, so a shortcut reads as something to press rather than as text.
private struct Keys: View {
    let keys: [String]
    init(_ keys: String...) { self.keys = keys }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .padding(.horizontal, 7)
                    .frame(minWidth: 24, minHeight: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.6)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys.joined(separator: " "))
    }
}

// MARK: - General

private struct GeneralPane: View {
    @ObservedObject var state: AppState
    @State private var sample = ""

    private var statusColor: Color {
        state.isActive ? .green : (state.trusted ? .orange : .red)
    }

    private var statusText: String {
        if !state.trusted { return "Needs one permission to start" }
        if !state.settings.enabled { return "Paused. Your typing is left alone." }
        if !state.engineReady { return "Starting…" }
        if !state.settings.autocorrect { return "On, but typo fixing is off in Typing" }
        return "On in every app"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sandalphon").font(.headline)
                        HStack(spacing: 6) {
                            Circle().fill(statusColor).frame(width: 7, height: 7)
                            Text(statusText).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 12)
                    if state.trusted {
                        Toggle("Correct my typing", isOn: Binding(get: { state.settings.enabled },
                                                                  set: { v in state.update { $0.enabled = v } }))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .help(state.settings.enabled ? "Pause Sandalphon" : "Turn Sandalphon back on")
                    }
                }
            }

            if !state.trusted {
                AccessibilitySetup(state: state)
            }

            if state.trusted {
            Section {
                TextEditor(text: $sample)
                    .font(.system(size: 13))
                    .frame(height: 46)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .overlay(alignment: .topLeading) {
                        if sample.isEmpty {
                            Text("Type with mistakes: teh quick brown fox, i dont knwo…")
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .disabled(!state.isActive)
            } header: {
                Text("Try it")
            } footer: {
                Note(!state.isActive ? "Works once Sandalphon is on."
                     : state.settings.autocorrect ? "Words are fixed when you press space. Press Delete right after to undo."
                     : "Typo fixing is off. Switch it on in Typing.")
            }
            }

            Section {
                SwitchRow(symbol: "power", color: .gray, title: "Open at login",
                          isOn: Binding(get: { state.launchAtLogin }, set: { state.setLaunchAtLogin($0) }))
                SwitchRow(symbol: "character.cursor.ibeam", color: .orange, title: "Turn off Apple’s autocorrect",
                          detail: "So two autocorrects don’t change the same word.",
                          isOn: Binding(get: { state.systemAutocorrectOff }, set: { state.setSystemAutocorrectOff($0) }))
                if state.updater != nil {
                    SwitchRow(symbol: "arrow.down.circle", color: .blue, title: "Update automatically",
                              isOn: Binding(get: { state.automaticUpdates }, set: { state.setAutomaticUpdates($0) }))
                }
            }

            Section {
                HStack {
                    Text(state.versionText).foregroundStyle(.secondary)
                    Spacer()
                    if state.updater != nil { Button("Check for Updates") { state.checkForUpdates() } }
                    if !state.starNoteHidden {
                        Button { state.openRepository() } label: { Label("Star on GitHub", systemImage: "star") }
                            .contextMenu { Button("Hide This") { state.hideStarNote() } }
                            .help("Free and open source, with no tracking. A star helps other people find it.")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// The one thing that matters before anything else works: letting Sandalphon see typing.
private struct AccessibilitySetup: View {
    @ObservedObject var state: AppState

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Text("Allow Sandalphon to see what you type")
                    .font(.headline)
                Text("macOS asks for your permission before any app can read and correct typing. Everything stays on this Mac.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    Step(number: 1, text: "Open Privacy & Security › Accessibility.")
                    Step(number: 2, text: "Switch Sandalphon on. If it is not in the list, drag the icon below into it.")
                    Step(number: 3, text: "Come back here. This page updates by itself.")
                }
                HStack(spacing: 16) {
                    Button("Open Accessibility Settings") { state.requestAccessibility() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    DraggableApp()
                    Spacer()
                }
                HStack(spacing: 4) {
                    Text("Switched on and nothing changed?")
                    Button("Restart Sandalphon") { state.relaunch() }.buttonStyle(.link)
                    Text("·")
                    Button("Show in Finder") { state.revealInFinder() }.buttonStyle(.link)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
    }

    private struct Step: View {
        let number: Int
        let text: String

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.accentColor))
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The app's own icon, draggable as a file so it can be dropped into the System Settings list.
private struct DraggableApp: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 32, height: 32)
            Text("Drag me").font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .foregroundStyle(.tertiary))
        .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
        .help("Drag into System Settings › Privacy & Security › Accessibility")
    }
}

// MARK: - Typing

private struct TypingPane: View {
    @ObservedObject var state: AppState
    @AppStorage("typingMoreShown") private var moreShown = false

    private func binding(_ key: WritableKeyPath<Settings, Bool>) -> Binding<Bool> {
        Binding(get: { state.settings[keyPath: key] }, set: { v in state.update { $0[keyPath: key] = v } })
    }

    var body: some View {
        Form {
            SetupBanner(state: state)

            Section {
                SwitchRow(symbol: "checkmark", color: .green, title: "Fix typos",
                          detail: "teh → the, when you press space",
                          isOn: binding(\.autocorrect))
                Group {
                    SwitchRow(symbol: "arrow.uturn.backward", color: .teal, title: "Fix earlier words",
                              detail: "got it form the shop → from",
                              isOn: binding(\.retro))
                    SwitchRow(symbol: "textformat", color: .indigo, title: "Capital letters",
                              detail: "Start of a sentence, i → I",
                              isOn: binding(\.capitalizeSentences))
                    SwitchRow(symbol: "mappin.and.ellipse", color: .pink, title: "Names and places",
                              detail: "london → London, iphone → iPhone",
                              isOn: binding(\.capitalizeNames))
                    SwitchRow(symbol: "text.badge.checkmark", color: .purple, title: "Small grammar slips",
                              detail: "could of → could have, a apple → an apple",
                              isOn: binding(\.grammar))
                }
                .disabled(!state.settings.autocorrect)
            }

            Section {
                LabeledContent("Undo a fix") {
                    HStack(spacing: 6) {
                        Text("right after").font(.callout).foregroundStyle(.secondary)
                        Keys("Delete")
                        Text("later").font(.callout).foregroundStyle(.secondary)
                        Keys("⌃", "⌥", "Z")
                    }
                }
            } footer: {
                Note("Undo a fix twice and Sandalphon leaves that word alone for good.")
            }

            Section {
                DisclosureGroup("More options", isExpanded: $moreShown) {
                    Picker("Suggestions", selection: Binding(get: { state.settings.mode },
                                                             set: { v in state.update { $0.mode = v } })) {
                        Text("When I press ⌥ Esc").tag(SuggestMode.onDemand)
                        Text("As I type").tag(SuggestMode.whileTyping)
                        Text("Never").tag(SuggestMode.never)
                    }
                    if state.settings.mode == .whileTyping {
                        Toggle("Suggest the next word", isOn: binding(\.predictions))
                    }
                    if state.settings.mode != .never {
                        Toggle("Tab picks the highlighted suggestion", isOn: binding(\.tabAccepts))
                    }
                    Toggle("Two spaces add a full stop", isOn: binding(\.doubleSpacePeriod))
                        .disabled(!state.settings.autocorrect)
                    Toggle("Shimmer a word when it is fixed later", isOn: binding(\.shimmer))
                        .disabled(!state.settings.autocorrect || !state.settings.retro)
                    Text("To fix a whole passage, select it, right-click and choose Services › Fix Typos with Sandalphon.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Apps

private struct AppsPane: View {
    @ObservedObject var state: AppState

    private struct Entry: Identifiable {
        let id: String
        let name: String
        let icon: NSImage
    }

    /// Excluded apps that are installed on this Mac. Ids of apps that are not installed stay in the list unseen.
    private var entries: [Entry] {
        state.settings.excluded.compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return Entry(id: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
                         icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Default exclusions that were removed and whose app is installed, so restoring them would change something.
    private var removedDefaults: [String] {
        Settings.defaultExcluded.filter {
            !state.settings.excluded.contains($0) && NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
        }
    }

    var body: some View {
        Form {
            SetupBanner(state: state)

            Section {
                let list = entries
                if list.isEmpty {
                    Text("Sandalphon is on in every app.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 10)
                } else {
                    ForEach(list) { entry in
                        HStack(spacing: 10) {
                            Image(nsImage: entry.icon).resizable().frame(width: 24, height: 24)
                            Text(entry.name)
                            Spacer()
                            Button {
                                state.toggleExcluded(entry.id)
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .symbolRenderingMode(.hierarchical)
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .help("Turn Sandalphon back on in \(entry.name)")
                            .accessibilityLabel("Turn Sandalphon back on in \(entry.name)")
                        }
                    }
                }
            } header: {
                Text("Sandalphon stays off in")
            } footer: {
                HStack {
                    Button("Add App…", action: add)
                    if !removedDefaults.isEmpty {
                        Button("Restore Defaults") {
                            state.update { s in s.excluded.formUnion(Settings.defaultExcluded) }
                        }
                        .help("Turn Sandalphon off again in the terminals, code editors and password managers it skips by default.")
                    }
                    Spacer()
                }
            }

            Section {
                Label("Terminals, code editors and password managers are here from the start.", systemImage: "terminal")
                Label("Password and search fields are always left alone.", systemImage: "lock")
                Label("Switch the app you are in from the menu bar icon.", systemImage: "menubar.arrow.up.rectangle")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private func add() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.application]
        open.directoryURL = URL(fileURLWithPath: "/Applications")
        open.allowsMultipleSelection = true
        open.prompt = "Turn Off in These Apps"
        guard open.runModal() == .OK else { return }
        for url in open.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !state.settings.excluded.contains(id) {
                state.toggleExcluded(id)
            }
        }
    }
}

// MARK: - Shortcuts

private struct ShortcutsPane: View {
    @ObservedObject var state: AppState
    @State private var editing: Shortcut?
    @State private var selection: Shortcut.ID?

    var body: some View {
        Form {
            SetupBanner(state: state)
            Section {
                if state.shortcuts.isEmpty {
                    VStack(spacing: 4) {
                        Image(systemName: "text.badge.plus").font(.title2).foregroundStyle(.secondary)
                        Text("No shortcuts yet")
                        Text("Type ;addr and get your whole address.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                } else {
                    ForEach(state.shortcuts) { s in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text(s.key)
                                .font(.system(.body, design: .monospaced))
                                .frame(width: 110, alignment: .leading)
                            Text(s.text.replacingOccurrences(of: "\n", with: " ⏎ "))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Edit") { editing = s }
                                .buttonStyle(.borderless)
                            Button {
                                state.updateShortcuts(state.shortcuts.filter { $0.id != s.id })
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .symbolRenderingMode(.hierarchical)
                                    .font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove \(s.key)")
                            .accessibilityLabel("Remove \(s.key)")
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { editing = s }
                    }
                }
            } header: {
                Text("Your shortcuts")
            } footer: {
                HStack {
                    Button("Add Shortcut…") { editing = Shortcut(key: "", text: "") }
                    Button("Show File in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([ShortcutStore.url])
                    }
                    .disabled(state.shortcuts.isEmpty)
                    Spacer()
                }
            }
            Section {
                Label("Type the shortcut, then a space. Delete right after puts it back.", systemImage: "text.cursor")
                Label("Saved only on this Mac.", systemImage: "lock")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .sheet(item: $editing) { s in
            ShortcutEditor(shortcut: s, isNew: !state.shortcuts.contains { $0.id == s.id }, takenKeys: state.shortcuts.filter { $0.id != s.id }.map(\.key)) { saved in
                var list = state.shortcuts
                if let i = list.firstIndex(where: { $0.id == saved.id }) { list[i] = saved } else { list.append(saved) }
                state.updateShortcuts(list)
            }
        }
    }
}

private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var shortcut: Shortcut
    /// Whether this is a shortcut being added, as opposed to one already in the list.
    let isNew: Bool
    let takenKeys: [String]
    let save: (Shortcut) -> Void

    private var problem: String? { ShortcutStore.problem(with: shortcut.key, others: takenKeys) }
    private var looksLikeWord: Bool { !shortcut.key.isEmpty && shortcut.key.allSatisfy(\.isLetter) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "New Shortcut" : "Edit Shortcut")
                .font(.headline)
            LabeledContent("Shortcut") {
                TextField("", text: $shortcut.key, prompt: Text(";addr"))
                    .font(.system(.body, design: .monospaced))
                    .frame(width: 200)
            }
            if let problem, !shortcut.key.isEmpty {
                Text(problem).font(.callout).foregroundStyle(.red)
            } else if looksLikeWord {
                Text("If you ever type “\(shortcut.key)” as a word, it will be expanded. Starting with a symbol, like ;\(shortcut.key), avoids that.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Text").font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $shortcut.text)
                .font(.body)
                .frame(minHeight: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(shortcut)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(problem != nil || shortcut.text.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

// MARK: - Privacy

private struct PrivacyPane: View {
    @ObservedObject var state: AppState
    @State private var confirming = false
    @State private var confirmingShortcuts = false

    var body: some View {
        Form {
            SetupBanner(state: state)
            Section {
                RowLabel(symbol: "lock.fill", color: .green, title: "What you type never leaves this Mac")
                RowLabel(symbol: "eye.slash.fill", color: .gray, title: "No account, no tracking, no analytics")
                RowLabel(symbol: "key.fill", color: .orange, title: "Password fields are invisible to it")
                RowLabel(symbol: "arrow.down", color: .blue, title: "It goes online only to check for updates")
                DisclosureGroup("What exactly is saved?") {
                    Text("To fit how you write, one file on this Mac keeps: words and short phrases you have used more than once; words whose fix you undid; repairs you made by hand the same way twice; and the names from your Mac account. Apart from a word whose fix you undid, nothing typed only once is saved, and nothing with a digit or symbol in it ever is. The file is readable only by you and kept out of Time Machine. Text shortcuts are in a second file, holding only what you entered in Shortcuts. If you pull the map in Style, the settings also keep the shape you asked for, how far it has leaned and a count of fixes: a few numbers, no words.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
            }
            Section("Learned from you") {
                LabeledContent("Words learned", value: state.learnedWords.formatted())
                LabeledContent("Text shortcuts", value: state.shortcuts.count.formatted())
                HStack {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([state.userModelURL])
                    }
                    Spacer()
                    Button("Delete Shortcuts…", role: .destructive) { confirmingShortcuts = true }
                        .disabled(state.shortcuts.isEmpty)
                    Button("Forget Everything…", role: .destructive) { confirming = true }
                }
            }
            Section {
                LabeledContent("Accessibility permission") {
                    HStack(spacing: 8) {
                        Text(state.trusted ? "Allowed" : "Not allowed").foregroundStyle(.secondary)
                        Button("Open System Settings") { NSWorkspace.shared.open(AppState.accessibilityURL) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Forget everything Sandalphon has learned from your typing?", isPresented: $confirming) {
            Button("Forget Everything", role: .destructive) { state.forgetLearned() }
        } message: {
            Text("Learned words and the fixes you undid are erased, and Style goes back to Balanced to lean afresh. Your shortcuts stay. This cannot be undone.")
        }
        .confirmationDialog("Delete all your text shortcuts?", isPresented: $confirmingShortcuts) {
            Button("Delete All Shortcuts", role: .destructive) { state.updateShortcuts([]) }
        } message: {
            Text("Their file is removed. This cannot be undone.")
        }
    }
}
