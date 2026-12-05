import SwiftUI
import TypeEngine

// The Style page: a map of what Sandalphon is good at, which the user pulls into the shape they want. Nothing
// is best at everything, and the map says so: its rim is the best Sandalphon can do at each skill, no shape
// reaches every rim, and pulling one corner out draws others in. Sandalphon then leans towards that shape by
// use: a step when its fixes are kept, a step back when they are undone (`Lean`).
//
// Every figure on the map was measured by us on public typing research and shipped with the app
// (`SkillMap.figures`); nothing the user types is read to draw it. What moves it along is a count of fixes made
// and undone, never a word.

extension SkillMap.Skill {
    var title: String {
        switch self {
        case .typos: return "Typos"
        case .messyWords: return "Messy words"
        case .wrongWords: return "Wrong words"
        case .handsOff: return "Light touch"
        case .rareWords: return "Unusual words"
        case .names: return "Names"
        }
    }

    /// The figure in a few words: "81 in 100", or "1 in 930" for the one that counts mistakes of its own.
    func figure(_ f: SkillFigures) -> String {
        func of100(_ v: Double) -> String { "\(Int(v.rounded())) in 100" }
        switch self {
        case .typos: return of100(f.typos)
        case .messyWords: return of100(f.messyWords)
        case .wrongWords: return of100(f.wrongWords)
        case .handsOff: return "1 in \((Int((1000 / max(f.wrongChanges, 0.01) / 10).rounded()) * 10).formatted())"
        case .rareWords: return of100(100 - f.rareChanged)
        case .names: return of100(100 - f.namesChanged)
        }
    }

    /// What the figure counts, to follow it: "81 in 100" + this.
    var meaning: String {
        switch self {
        case .typos: return "misspelled words are fixed as you type, like teh → the."
        case .messyWords: return "words with two or more slips in them are still fixed."
        case .wrongWords: return "real words typed by mistake are caught, like form for from."
        case .handsOff: return "words is changed to something you did not mean. Fewer is better."
        case .rareWords: return "rare words it does not know are left the way you typed them."
        case .names: return "first names it does not know are left alone, even without a capital."
        }
    }
}

extension SkillMap.Skill {
    /// The places the map can be pulled to by this corner, from where the target is: the corners that answer
    /// to boldness with typos move along that, wrong words along the other, and a light touch along both.
    func pulls(from target: Steering) -> [Steering] {
        let range = -Steering.reach...Steering.reach
        switch self {
        case .typos, .messyWords, .rareWords, .names: return range.map { Steering(typos: $0, words: target.words) }
        case .wrongWords: return range.map { Steering(typos: target.typos, words: $0) }
        case .handsOff:
            var seen = Set<Steering>()
            return (-2 * Steering.reach...2 * Steering.reach)
                .map { Steering(typos: target.typos + $0, words: target.words + $0) }
                .filter { seen.insert($0).inserted }
        }
    }
}

extension Lean.Pace {
    var title: String {
        switch self {
        case .chill: return "Chill"
        case .standard: return "Standard"
        case .aggressive: return "Aggressive"
        }
    }

    /// How it moves, for the note under the control.
    var detail: String {
        let lead: String
        switch self {
        case .chill: lead = "Takes its time: a step after about \(stepPoints) fixes."
        case .standard: lead = "A step after about \(stepPoints) fixes."
        case .aggressive: lead = "In a hurry: a step after about \(stepPoints) fixes."
        }
        return lead + " A fix you undo holds a bolder lean back, so it settles where you are comfortable."
    }
}

// MARK: - The map

/// Six numbers that can be animated together, so the shape glides from one leaning to the next.
private struct Six: VectorArithmetic {
    var v: [Double]
    init(_ v: [Double]) { self.v = v }
    static var zero: Six { Six(Array(repeating: 0, count: 6)) }
    static func + (a: Six, b: Six) -> Six { Six(zip(a.v, b.v).map(+)) }
    static func - (a: Six, b: Six) -> Six { Six(zip(a.v, b.v).map(-)) }
    mutating func scale(by k: Double) { v = v.map { $0 * k } }
    var magnitudeSquared: Double { v.reduce(0) { $0 + $1 * $1 } }
}

private enum Web {
    static let skills = SkillMap.Skill.allCases
    /// The weakest leaning on a skill still reaches this far out, so the shape never collapses to a point.
    static let inner = 0.34

    static func reach(_ steering: Steering) -> Six { Six(skills.map { SkillMap.reach($0, steering) }) }

    /// Corner `i` of the map, clockwise from the top, `reach` of the way from the inner ring to the rim.
    static func point(_ i: Int, reach: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = (-90 + 60 * Double(i)) * .pi / 180
        let r = radius * (inner + (1 - inner) * reach)
        return CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
    }
}

private struct WebShape: Shape {
    var reach: Six
    let radius: CGFloat
    var animatableData: Six {
        get { reach }
        set { reach = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        var path = Path()
        for i in 0..<6 {
            let p = Web.point(i, reach: reach.v[i], center: center, radius: radius)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

/// The map itself: where Sandalphon is now, filled, and the shape it is heading for, dashed, with a handle on
/// each corner to pull. Pointing at a corner reports it through `hovered` and shows how far it can go.
private struct SkillChart: View {
    let now: Steering
    let target: Steering
    @Binding var hovered: SkillMap.Skill?
    let pull: (Steering) -> Void
    /// The corner being dragged.
    @State private var grabbed: Int?

    private static let radius: CGFloat = 84
    private static let size = CGSize(width: 330, height: 226)
    private var center: CGPoint { CGPoint(x: Self.size.width / 2, y: Self.size.height / 2) }

    var body: some View {
        let reach = Web.reach(now), aim = Web.reach(target)
        ZStack {
            // The rings and spokes. The rim is the best any shape does at that skill; the inner ring the least.
            ForEach([1.0, 0.5, 0.0], id: \.self) { level in
                WebShape(reach: Six(Array(repeating: level, count: 6)), radius: Self.radius)
                    .stroke(Color.primary.opacity(level == 1 ? 0.16 : 0.08), lineWidth: 1)
            }
            Path { p in
                for i in 0..<6 {
                    p.move(to: center)
                    p.addLine(to: Web.point(i, reach: 1, center: center, radius: Self.radius))
                }
            }
            .stroke(Color.primary.opacity(0.08), lineWidth: 1)

            // How far the corner under the pointer can be pulled, with everything else where it is.
            if let hovered, let i = Web.skills.firstIndex(of: hovered) {
                let span = hovered.pulls(from: target).map { SkillMap.reach(hovered, $0) }
                Path { p in
                    p.move(to: Web.point(i, reach: span.min() ?? 0, center: center, radius: Self.radius))
                    p.addLine(to: Web.point(i, reach: span.max() ?? 1, center: center, radius: Self.radius))
                }
                .stroke(Color.accentColor.opacity(0.3), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            }

            WebShape(reach: reach, radius: Self.radius).fill(Color.accentColor.opacity(0.2))
            WebShape(reach: reach, radius: Self.radius).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            if target != now {
                WebShape(reach: aim, radius: Self.radius)
                    .stroke(Color.accentColor.opacity(0.8), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay {
            ForEach(Array(Web.skills.enumerated()), id: \.offset) { i, skill in
                let on = hovered == skill
                if target != now {
                    Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                        .position(Web.point(i, reach: reach.v[i], center: center, radius: Self.radius))
                }
                // The handle: on the shape being pulled.
                Circle()
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .frame(width: on ? 13 : 10, height: on ? 13 : 10)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                    .position(Web.point(i, reach: aim.v[i], center: center, radius: Self.radius))
                label(i, skill, on: on)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: now)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: target)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard grabbed == nil else { return }
            switch phase {
            case .active(let p): hovered = corner(at: p).map { Web.skills[$0] }
            case .ended: hovered = nil
            }
        }
        .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
            guard let i = grabbed ?? corner(at: drag.startLocation) else { return }
            grabbed = i
            let skill = Web.skills[i]
            hovered = skill
            // How far out along this corner's spoke the pointer is, as a reach from 0 to 1.
            let angle = (-90 + 60 * Double(i)) * .pi / 180
            let along = (drag.location.x - center.x) * cos(angle) + (drag.location.y - center.y) * sin(angle)
            let want = min(max((along / Self.radius - Web.inner) / (1 - Web.inner), 0), 1)
            // The nearest shape that puts the corner there; of equals, the one that moves the least.
            let best = skill.pulls(from: target).min { a, b in
                let da = abs(SkillMap.reach(skill, a) - want), db = abs(SkillMap.reach(skill, b) - want)
                return da != db ? da < db : target.steps(to: a) < target.steps(to: b)
            }
            if let best, best != target { pull(best) }
        }.onEnded { _ in grabbed = nil })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Skill map")
        .accessibilityValue(spoken)
    }

    private func label(_ i: Int, _ skill: SkillMap.Skill, on: Bool) -> some View {
        let p = Web.point(i, reach: 1, center: center, radius: Self.radius + 12)
        let side: CGFloat = (i == 0 || i == 3) ? 0 : (i < 3 ? 1 : -1)
        let width: CGFloat = 92
        return Text(skill.title)
            .font(.system(size: 11, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .frame(width: width, alignment: side == 0 ? .center : (side > 0 ? .leading : .trailing))
            .position(x: p.x + side * (width / 2 + 2), y: p.y + (i == 0 ? -6 : i == 3 ? 6 : 0))
    }

    /// The corner a point of the pointer belongs to: the nearest one by angle, anywhere but the very middle.
    private func corner(at p: CGPoint) -> Int? {
        let dx = p.x - center.x, dy = p.y - center.y
        guard dx * dx + dy * dy > 14 * 14 else { return nil }
        var degrees = atan2(dy, dx) * 180 / .pi + 90
        if degrees < 0 { degrees += 360 }
        return Int((degrees / 60).rounded()) % 6
    }

    private var spoken: String {
        guard let f = SkillMap.figures(for: now) else { return "" }
        return Web.skills.map { "\($0.title): \($0.figure(f)) \($0.meaning)" }.joined(separator: " ")
    }
}

// MARK: - The page

struct StylePane: View {
    @ObservedObject var state: AppState
    @State private var hovered: SkillMap.Skill? = StylePane.previewHover
    /// For the snapshot tool only: the corner to show as pointed at, since no pointer is there to do it.
    static var previewHover: SkillMap.Skill?

    private var lean: Lean { state.lean }
    private var untouched: Bool { lean.target == .balanced && lean.position == .balanced }

    private func aim(_ target: Steering) { state.update { $0.target = target } }

    var body: some View {
        Form {
            SetupBanner(state: state)

            Section {
                HStack(alignment: .center, spacing: 6) {
                    SkillChart(now: lean.position, target: lean.target, hovered: $hovered, pull: aim)
                    readout
                        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
                }
            } footer: {
                Note("The rim is the best Sandalphon can do at each skill. No shape reaches every rim: pull one corner out and others come in.")
            }

            Section {
                dial("Typos", symbol: "checkmark", color: .green,
                     value: Binding(get: { lean.target.typos }, set: { aim(Steering(typos: $0, words: lean.target.words)) }))
                dial("Wrong words", symbol: "arrow.uturn.backward", color: .teal,
                     value: Binding(get: { lean.target.words }, set: { aim(Steering(typos: lean.target.typos, words: $0)) }))
                Picker("Pace", selection: Binding(get: { lean.pace }, set: { v in state.update { $0.pace = v } })) {
                    ForEach(Lean.Pace.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(progressText)
                        Spacer()
                        Button("Back to Balanced") { state.backToBalanced() }
                            .controlSize(.small)
                            .disabled(untouched)
                            .help("Balanced at once, with nothing to lean towards")
                    }
                    if lean.stepsToGo > 0 {
                        ProgressView(value: lean.fill)
                            .accessibilityLabel("Fixes towards the next step")
                    }
                }
            } header: {
                Text("Pull it your way")
            } footer: {
                Note(lean.pace.detail + " It counts fixes made and undone to do this: numbers, never a word.")
            }
        }
        .formStyle(.grouped)
    }

    private var progressText: String {
        if untouched { return "Balanced. Drag a corner of the map, or a slider." }
        if lean.stepsToGo == 0 { return lean.target == .balanced ? "Back at Balanced" : "It has got there" }
        return "Leaning as you type: \(lean.stepsToGo) \(lean.stepsToGo == 1 ? "step" : "steps") to go"
    }

    /// One of the two things that can be leaned, as a slider from careful to bold.
    private func dial(_ title: String, symbol: String, color: Color, value: Binding<Int>) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                Text("Careful").font(.callout).foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                       in: Double(-Steering.reach)...Double(Steering.reach), step: 1)
                    .frame(width: 200)
                    .accessibilityLabel(title)
                    .accessibilityValue(value.wrappedValue == 0 ? "As shipped" : "\(abs(value.wrappedValue)) towards \(value.wrappedValue > 0 ? "bold" : "careful")")
                Text("Bold").font(.callout).foregroundStyle(.secondary)
            }
        } label: {
            HStack(spacing: 10) {
                Tile(symbol: symbol, color: color)
                Text(title)
            }
        }
    }

    /// Beside the map: the corner the pointer is on, or else the shape it is heading for and what that costs.
    @ViewBuilder private var readout: some View {
        let now = SkillMap.figures(for: lean.position), there = SkillMap.figures(for: lean.target)
        VStack(alignment: .leading, spacing: 4) {
            if let hovered, let now {
                Text(hovered.title).font(.headline)
                Text(hovered.figure(now))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                Text(hovered.meaning).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let there, hovered.figure(there) != hovered.figure(now) {
                    Text("Heading for \(hovered.figure(there))").font(.caption).foregroundStyle(.secondary)
                        .padding(.top, 2)
                }
                Text(limits(hovered)).font(.caption).foregroundStyle(.tertiary)
            } else {
                Text(untouched ? "Balanced" : "Your shape").font(.headline)
                let gains = changed(by: 1), costs = changed(by: -1)
                if !gains.isEmpty { trade("arrow.up.right", .green, "Better at", gains) }
                if !costs.isEmpty { trade("arrow.down.right", .orange, "Gives up some", costs) }
                if gains.isEmpty && costs.isEmpty {
                    Text("How Sandalphon comes: some of everything.").font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(lean.target == lean.position ? "Drag a corner to pull the map. Point at one for its numbers."
                     : "Filled: where it is now. Dashed: where you pulled it. It gets there as you type.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    /// The least and the most any shape does at a skill: what the inner ring and the rim stand for.
    private func limits(_ skill: SkillMap.Skill) -> String {
        let all = Steering.all.compactMap { s in SkillMap.figures(for: s).map { (SkillMap.reach(skill, s), skill.figure($0)) } }
        guard let low = all.min(by: { $0.0 < $1.0 }), let high = all.max(by: { $0.0 < $1.0 }) else { return "" }
        return "At best \(high.1), at least \(low.1)."
    }

    /// The skills the target shape moves clearly up (`sign` 1) or down (-1) from Balanced.
    private func changed(by sign: Double) -> [String] {
        Web.skills.filter { (SkillMap.reach($0, lean.target) - SkillMap.reach($0, .balanced)) * sign > 0.08 }.map(\.title)
    }

    private func trade(_ symbol: String, _ color: Color, _ lead: String, _ skills: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(color)
                .accessibilityHidden(true)
            Text("\(lead) \(skills.map { $0.lowercased() }.formatted(.list(type: .and)))")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
