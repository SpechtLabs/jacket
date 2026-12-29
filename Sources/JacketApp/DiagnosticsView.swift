import AppKit
import JacketModel
import PodDiagnostics
import SwiftUI
import UniformTypeIdentifiers

/// How the iPod is doing: what needs attention, the read test, and everything else with its source.
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @Environment(WindowState.self) private var window
    @State private var entry: ReadingEntry?

    var body: some View {
        let d = model.diagnostics
        Group {
            if let report = d.report { page(report, d) } else if d.isLooking { looking(d) } else if model.connectedPod == nil {
                Panel(symbol: "stethoscope", title: "No iPod to look at", text: "Connect an iPod classic. jacket then shows its firmware, its connection, the state of its disk and its music data. It only reads.") {}
            } else if d.problem == nil, !d.isBusy {
                Panel(symbol: "stethoscope", title: "An iPod is connected", text: "jacket can look at its firmware, its connection, the state of its disk and its music data. It only reads.") {
                    Button("Have a Look") { model.checkHealthAgain() }.controlSize(.large).disabled(!model.canTest)
                }
            } else {
                Panel(symbol: "exclamationmark.triangle", title: "jacket couldn't have a look", text: d.problem ?? "Something else is using the iPod at the moment.") {
                    Button("Look Again") { model.checkHealthAgain() }.controlSize(.large).disabled(!model.canTest)
                }
            }
        }
        // Orange is for what a sync changes.
        .tint(.primary)
        .sheet(item: $entry) { ReadingSheet(entry: $0) }
        .onChange(of: window.openSheet) { entry = window.openSheet.flatMap(ReadingEntry.init) }
    }

    private func looking(_ d: Diagnostics) -> some View {
        Panel(symbol: "stethoscope", title: "Having a look", text: (d.stage ?? .identity).text + ". An old disk needs a moment to wake up.") { ProgressView().controlSize(.small).accessibilityLabel("Looking") }
    }

    private func page(_ report: Report, _ d: Diagnostics) -> some View {
        ScrollViewReader { reader in
        List {
            Section { Summary(report: report).listRowSeparator(.hidden) }
            if !report.attention.isEmpty {
                Section { ForEach(report.attention.map(Attention.init)) { FindingRow(finding: $0.finding, style: .attention) } } header: { GroupHeading("Needs attention") }
            }
            Section { ReadTestView(result: report.readTest).listRowSeparator(.hidden).id("test") } header: { GroupHeading("Read test", "reads your songs, writes nothing") }
            ForEach(report.groups) { group in
                Section {
                    if group.kind == .smart && report["smart.values"]?.state != .notAvailable || group.kind == .battery { OnScreenValues(kind: group.kind, entry: $entry).listRowSeparator(.hidden, edges: .top).id(group.kind.rawValue) }
                    ForEach(group.findings) { FindingRow(finding: $0, style: .plain) }
                } header: { GroupHeading(group.title) }
            }
        }
        .listStyle(.inset).scrollEdgeEffectStyle(.hard, for: .top)
        .onChange(of: window.scrollTarget) { if let t = window.scrollTarget { reader.scrollTo(t, anchor: .center) } }
        }
    }
}

private struct GroupHeading: View {
    let title: String, detail: String
    init(_ title: String, _ detail: String = "") { self.title = title; self.detail = detail }
    var body: some View {
        HStack(alignment: .firstTextBaseline) { Text(title).font(.headline).foregroundStyle(.primary); Text(detail).foregroundStyle(.secondary) }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// What was found in a sentence, and what can be done with the report.
private struct Summary: View {
    let report: Report
    @Environment(AppModel.self) private var model
    @State private var withPrivateData = false
    @State private var isCopied = false

    var body: some View {
        let d = model.diagnostics
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(report.summary).font(.largeTitle.weight(.bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text("\(report.name). Checked \(Wording.day(report.date, withTime: true)).\(d.isConnected ? "" : " The iPod isn't connected any more.")\(d.isConnected && d.isOutdated && !d.isLooking ? " Something may have changed since, so look again." : "")").font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = d.problem { Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor) }
            HStack(spacing: 10) {
                Button(isCopied ? "Copied" : "Copy Report", systemImage: isCopied ? "checkmark" : "doc.on.doc") { copy() }
                Button("Save Report\u{2026}", systemImage: "square.and.arrow.down") { if let r = d.report(withPrivateData: withPrivateData) { Actions.save(r, named: d.fileName) } }
                Button("Look Again", systemImage: "arrow.clockwise") { model.checkHealthAgain() }.disabled(!model.canTest)
                if d.isLooking { ProgressView().controlSize(.small).accessibilityLabel("Looking") }
                Spacer(minLength: 0)
            }
            Toggle("Include serial number and GUID", isOn: $withPrivateData).toggleStyle(.checkbox)
                .help("Without them you can post the report. The volume's name is left out as well.")
        }
        .padding(.top, 10).padding(.bottom, 6)
    }

    private func copy() {
        guard let r = model.diagnostics.report(withPrivateData: withPrivateData) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(r.text(), forType: .string)
        isCopied = true
        AccessibilityNotification.Announcement("Report copied").post()
        Task { try? await Task.sleep(for: .seconds(2)); isCopied = false }
    }
}

extension Finding.State {
    /// Every state has its own shape, so that it can be told without the colour.
    var symbol: String {
        switch self {
        case .problem: "xmark.octagon.fill"
        case .look: "exclamationmark.triangle.fill"
        case .fine: "checkmark"
        case .fact: "info.circle"
        case .notAvailable: "minus.circle"
        case .notChecked: "circle.dashed"
        }
    }
    var colour: Color { switch self { case .problem: .red; case .look: .yellow; case .fine: .green; default: .secondary } }
}

/// A finding in the list at the top. It's in its group as well, and a list needs to tell the two rows apart.
private struct Attention: Identifiable {
    let finding: Finding
    var id: String { "attention." + finding.id }
}

private struct FindingRow: View {
    enum Style { case attention, plain }
    let finding: Finding, style: Style
    @State private var isOpen = false

    var body: some View {
        // In its group, a finding that's explained at the top keeps to one line.
        let isBrief = style == .plain && (finding.state == .problem || finding.state == .look)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: finding.state.symbol).foregroundStyle(finding.state.colour).fontWeight(finding.state == .fine ? .bold : .regular).frame(width: 18, height: 18).help(finding.state.word).accessibilityLabel(finding.state.word)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(finding.title).fontWeight(.medium)
                    Text(finding.value ?? finding.state.word.lowercased()).foregroundStyle(finding.value == nil ? .secondary : .primary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if isBrief { Text("Explained above.").font(.callout).foregroundStyle(.secondary) } else {
                    Text(finding.meaning).font(.callout).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let basis = finding.basis { Text("Measured against: \(basis)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    Text("From: \(finding.source)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if !finding.details.isEmpty { details }
                }
            }.frame(maxWidth: 760, alignment: .leading)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(isOpen ? 90 : 0)).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(isOpen ? "Hide the list" : finding.details.count == 1 ? "Show which one" : "Show all \(finding.details.count)")
                }.contentShape(.rect)
            }.buttonStyle(.plain).font(.callout)
            if isOpen { VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(finding.details.prefix(200).enumerated()), id: \.offset) { Text($1).textSelection(.enabled) }
                if finding.details.count > 200 { Text("And \(finding.details.count - 200) more. The report lists all of them.") }
            }.font(.callout).foregroundStyle(.secondary).padding(.leading, 14) }
        }.padding(.top, 1)
    }
}

// MARK: Values from the iPod's screen

/// What to do for the values that don't come over the cable, and what was typed in so far.
private struct OnScreenValues: View {
    let kind: Report.Group.Kind
    @Binding var entry: ReadingEntry?
    @Environment(AppModel.self) private var model

    var body: some View {
        let d = model.diagnostics
        VStack(alignment: .leading, spacing: 10) {
            Text(kind == .smart ? "The iPod shows these in its own diagnostic mode. Read them there and type them in; jacket keeps them with the date, so that a second reading shows what changed."
                : "The iPod shows the voltage in its diagnostic mode. How long it plays is the better test.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 760, alignment: .leading)
            HStack(spacing: 10) {
                if kind == .smart { Button("Read Them Off the iPod\u{2026}") { entry = .smart } } else {
                    Button("Read the Voltage\u{2026}") { entry = .voltage }
                    Button("Test the Run Time\u{2026}") { entry = .runTime }
                }
            }.disabled(d.isTesting)
            if kind == .smart { History(readings: d.readings.filter { $0.reallocs != nil || $0.pending != nil || $0.retracts != nil || $0.hours != nil || $0.startStops != nil || $0.temperature != nil }) }
        }.padding(.vertical, 4).padding(.leading, 28)
    }
}

/// Readings next to each other, the newest on the right.
private struct History: View {
    let readings: [Reading]
    @Environment(AppModel.self) private var model
    private static let lines: [(String, KeyPath<Reading, Int?> & Sendable)] = [("Reallocs", \.reallocs), ("Pending Sectors", \.pending), ("Retracts", \.retracts), ("PowerOn Hours", \.hours), ("Start/Stops", \.startStops), ("Temperature, °C", \.temperature)]

    var body: some View {
        if !readings.isEmpty {
            let shown = readings.suffix(5)
            Grid(alignment: .trailing, horizontalSpacing: 22, verticalSpacing: 5) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    ForEach(shown) { r in
                        Text(r.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Wording.locale))).font(.callout.weight(.medium))
                            .contextMenu { Button("Delete This Reading", role: .destructive) { model.diagnostics.remove(r.id) } }.help("Right-click to delete this reading")
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Self.lines, id: \.0) { name, key in
                    if shown.contains(where: { $0[keyPath: key] != nil }) {
                        GridRow {
                            Text(name).foregroundStyle(.secondary)
                            ForEach(shown) { r in Text(r[keyPath: key].map { $0.formatted(.number.locale(Wording.locale)) } ?? "\u{2013}").monospacedDigit() }
                        }.accessibilityElement(children: .combine)
                    }
                }
            }.font(.callout).fixedSize()
        }
    }
}

enum ReadingEntry: String, Identifiable { case smart, voltage, runTime; var id: String { rawValue } }

/// The way to the values on the iPod, and the fields for them.
private struct ReadingSheet: View {
    let entry: ReadingEntry
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var reading = Reading()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if entry == .runTime { steps("How to do it", ServiceGuide.runTime) } else {
                        steps("Open the iPod's diagnostic mode", ServiceGuide.enter)
                        steps("Find the values", entry == .smart ? ServiceGuide.smart : ServiceGuide.battery)
                    }
                    fields
                    if entry != .runTime {
                        Text("To leave: \(ServiceGuide.leave)").fixedSize(horizontal: false, vertical: true)
                        ForEach(ServiceGuide.warnings.prefix(entry == .smart ? 3 : 0), id: \.self) { w in Label { Text(w).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityLabel("Warning") }.font(.callout) }
                        Text("Apple never published this for the iPod classic. The steps come from: \(ServiceGuide.sources.joined(separator: "; ")).").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                if !model.diagnostics.canKeepReadings { Text("jacket can't keep them, because it doesn't know this iPod's GUID.").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { model.diagnostics.add(reading); dismiss() }.keyboardShortcut(.defaultAction).disabled(reading.isEmpty || !isPlausible || !model.diagnostics.canKeepReadings)
            }.padding(16)
        }
        .frame(width: 560, height: entry == .smart ? 660 : entry == .voltage ? 560 : 400)
        .tint(.primary)
    }

    private var title: String { switch entry { case .smart: "The disk's own record"; case .voltage: "The battery's voltage"; case .runTime: "How long the battery lasts" } }
    private var isPlausible: Bool {
        [reading.retracts, reading.reallocs, reading.pending, reading.hours, reading.startStops].allSatisfy { ($0 ?? 0) >= 0 } && (reading.millivolts.map { (1000...9999).contains($0) } ?? true) && (reading.hoursPlayed.map { $0 > 0 && $0 < 200 } ?? true)
    }

    private func steps(_ title: String, _ list: [ServiceGuide.Step]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline)
            ForEach(list) { s in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(s.id).").monospacedDigit().foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                    Text(s.text).fixedSize(horizontal: false, vertical: true)
                }.accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var fields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry == .runTime ? "Type in the result" : "Type in what it says").font(.headline)
            if entry == .smart { Text("Leave out what your iPod doesn't show.").font(.callout).foregroundStyle(.secondary) }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                switch entry {
                case .smart:
                    GridRow { field("Reallocs", $reading.reallocs); field("PowerOn Hours", $reading.hours) }
                    GridRow { field("Pending Sectors", $reading.pending); field("Start/Stops", $reading.startStops) }
                    GridRow { field("Retracts", $reading.retracts); field("Temp: Current", $reading.temperature) }
                    GridRow { field("Temp: Min", $reading.coldest); field("Temp: Max", $reading.hottest) }
                case .voltage: GridRow { field("Voltage in mV", $reading.millivolts) }
                case .runTime:
                    GridRow { Text("Hours of music"); TextField("Hours of music", value: $reading.hoursPlayed, format: .number.locale(.current), prompt: Text("24")).labelsHidden().frame(width: 90) }
                }
                GridRow { Text("Date"); DatePicker("Date", selection: $reading.date, in: ...Date.now, displayedComponents: .date).labelsHidden().gridCellColumns(3) }
            }.textFieldStyle(.roundedBorder)
        }
    }

    @ViewBuilder private func field(_ name: String, _ value: Binding<Int?>) -> some View {
        Text(name)
        TextField(name, value: value, format: .number.grouping(.never), prompt: Text("\u{2013}")).labelsHidden().frame(width: 90)
    }
}

extension Actions {
    static func save(_ report: Report, named name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.plainText, .json]
        panel.showsContentTypes = true
        panel.message = report.isAnonymous ? "Without the serial number, the GUID and the volume's name." : "With this iPod's serial number and GUID."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = url.pathExtension.lowercased() == "json" ? try report.json() : Data(report.text().utf8)
            try data.write(to: url, options: .atomic)
        } catch { NSAlert(error: error).runModal() }
    }
}
