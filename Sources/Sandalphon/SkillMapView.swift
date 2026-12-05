import SwiftUI
import TypeEngine

// The Style page: a map of what Sandalphon is good at, and a way to lean it. Every figure on it was measured by
// us on public typing research and shipped with the app (`SkillMap.figures`); nothing the user types is counted,
// kept or read to draw it, so it promises nothing the Privacy page does not already.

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

    /// The leaning that stretches the map furthest this way, for a click on the corner.
    var direction: Steering.Direction {
        switch self {
        case .typos, .messyWords: return .typos
        case .wrongWords: return .wrongWords
        case .handsOff, .rareWords, .names: return .handsOff
        }
    }
}

extension Steering.Direction {
    var title: String {
        switch self {
        case .balanced: return "Balanced"
        case .typos: return "Fix more typos"
        case .wrongWords: return "Catch wrong words"
        case .handsOff: return "Leave more alone"
        }
    }

    var detail: String {
        switch self {
        case .balanced: return "How Sandalphon comes: some of everything."
        case .typos: return "Bolder with misspelled words. Changes more names."
        case .wrongWords: return "form → from, more often. More guesses that miss."
        case .handsOff: return "Only the surest fixes. Names stay as typed."
        }
    }

    var symbol: String {
        switch self {
        case .balanced: return "hexagon"
        case .typos: return "checkmark"
        case .wrongWords: return "arrow.uturn.backward"
        case .handsOff: return "hand.raised.fill"
        }
    }

    var color: Color {
        switch self {
        case .balanced: return .gray
        case .typos: return .green
        case .wrongWords: return .teal
        case .handsOff: return .orange
        }
    }
}

extension Steering.Strength {
    var title: String {
        switch self {
        case .chill: return "Chill"
        case .standard: return "Standard"
        case .aggressive: return "Aggressive"
        }
    }

    var detail: String {
        switch self {
        case .chill: return "A small lean. You will hardly notice what it costs."
        case .standard: return "A clear lean, with a cost you may notice now and then."
        case .aggressive: return "As far as it goes. What it gives up will show."
        }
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

/// The map itself. Pointing at a corner reports it through `hovered`; clicking one asks to lean that way.
private struct SkillChart: View {
    let steering: Steering
    @Binding var hovered: SkillMap.Skill?
    let lean: (Steering.Direction) -> Void

    private static let radius: CGFloat = 84
    private static let size = CGSize(width: 330, height: 226)
    private var center: CGPoint { CGPoint(x: Self.size.width / 2, y: Self.size.height / 2) }

    var body: some View {
        let reach = Web.reach(steering)
        ZStack {
            // The rings and spokes: rim, halfway and the inner ring every leaning reaches.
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

            // Where Balanced sits, for comparison, once the user has leaned away from it.
            if steering != .balanced {
                WebShape(reach: Web.reach(.balanced), radius: Self.radius)
                    .stroke(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            WebShape(reach: reach, radius: Self.radius).fill(Color.accentColor.opacity(0.2))
            WebShape(reach: reach, radius: Self.radius).stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay {
            ForEach(Array(Web.skills.enumerated()), id: \.offset) { i, skill in
                let on = hovered == skill
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: on ? 11 : 7, height: on ? 11 : 7)
                    .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                    .position(Web.point(i, reach: reach.v[i], center: center, radius: Self.radius))
                label(i, skill, on: on)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: steering)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let p): hovered = skill(at: p)
            case .ended: hovered = nil
            }
        }
        .onTapGesture { if let hovered { lean(hovered.direction) } }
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
    private func skill(at p: CGPoint) -> SkillMap.Skill? {
        let dx = p.x - center.x, dy = p.y - center.y
        guard dx * dx + dy * dy > 14 * 14 else { return nil }
        var degrees = atan2(dy, dx) * 180 / .pi + 90
        if degrees < 0 { degrees += 360 }
        return Web.skills[Int((degrees / 60).rounded()) % 6]
    }

    private var spoken: String {
        guard let f = SkillMap.figures(for: steering) else { return "" }
        return Web.skills.map { "\($0.title): \($0.figure(f)) \($0.meaning)" }.joined(separator: " ")
    }
}

// MARK: - The page

struct StylePane: View {
    @ObservedObject var state: AppState
    @State private var hovered: SkillMap.Skill? = StylePane.previewHover
    /// For the snapshot tool only: the corner to show as pointed at, since no pointer is there to do it.
    static var previewHover: SkillMap.Skill?

    private var steering: Steering { state.settings.steering }

    private func set(_ steering: Steering) { state.update { $0.steering = steering } }

    private func lean(_ direction: Steering.Direction) {
        set(Steering(direction: direction, strength: steering.direction == .balanced ? .standard : steering.strength))
    }

    var body: some View {
        Form {
            SetupBanner(state: state)

            Section {
                HStack(alignment: .center, spacing: 6) {
                    SkillChart(steering: steering, hovered: $hovered, lean: lean)
                    readout
                        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                }
            } footer: {
                Note("Measured by us on public typing research, not on you. Nothing you type is counted to draw this.")
            }

            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                    ForEach(Steering.Direction.allCases, id: \.self) { direction in
                        DirectionCard(direction: direction, chosen: steering.direction == direction) { lean(direction) }
                    }
                }
                .padding(.vertical, 2)
                Picker("How far", selection: Binding(get: { steering.strength },
                                                     set: { set(Steering(direction: steering.direction, strength: $0)) })) {
                    ForEach(Steering.Strength.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(steering.direction == .balanced)
            } header: {
                Text("Lean it your way")
            } footer: {
                Note(steering.direction == .balanced
                     ? "Nothing is best at everything: fix more and more right words get changed too. Pick what matters to you."
                     : steering.strength.detail)
            }
        }
        .formStyle(.grouped)
    }

    /// Beside the map: the corner the pointer is on, or else what the chosen leaning gains and gives up.
    @ViewBuilder private var readout: some View {
        let figures = SkillMap.figures(for: steering), balanced = SkillMap.figures(for: .balanced)
        VStack(alignment: .leading, spacing: 4) {
            if let hovered, let figures {
                Text(hovered.title).font(.headline)
                Text(hovered.figure(figures))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                Text(hovered.meaning).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if steering != .balanced, let balanced, hovered.figure(balanced) != hovered.figure(figures) {
                    Text("Balanced: \(hovered.figure(balanced))").font(.caption).foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            } else {
                Text(steering.direction == .balanced ? "Balanced" : "\(steering.direction.title), \(steering.strength.title.lowercased())")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                let gains = changed(by: 1), costs = changed(by: -1)
                if !gains.isEmpty { trade("arrow.up.right", .green, "Better at", gains) }
                if !costs.isEmpty { trade("arrow.down.right", .orange, "Gives up some", costs) }
                if gains.isEmpty && costs.isEmpty {
                    Text(steering.direction.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Point at a corner for its numbers. Click one to lean that way.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    /// The skills this leaning moves clearly up (`sign` 1) or down (-1) from Balanced.
    private func changed(by sign: Double) -> [String] {
        Web.skills.filter { (SkillMap.reach($0, steering) - SkillMap.reach($0, .balanced)) * sign > 0.1 }.map(\.title)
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

/// One of the four ways to lean, as a card to click.
private struct DirectionCard: View {
    let direction: Steering.Direction
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Tile(symbol: direction.symbol, color: direction.color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(direction.title).fontWeight(chosen ? .semibold : .regular)
                    Text(direction.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(chosen ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(chosen ? Color.accentColor : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(direction.title). \(direction.detail)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
