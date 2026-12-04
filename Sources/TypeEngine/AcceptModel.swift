import Foundation

/// How likely the best correction of a word that is not a word is the word that was meant: a few hundred small
/// decision trees learned from real typing, read from `Data/decision.txt`. Used next to the hand-written rules,
/// to make a change they hold back when it is nearly certain and to hold back one they would make when it is not.
struct AcceptModel {
    private struct Node { let feature: Int32; let threshold: Float; let left: Int32; let right: Int32; let value: Float }
    private var trees: [[Node]] = []
    private var base: Float = 0
    private(set) var features = 0

    init?(url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            if line.hasPrefix("features ") {
                // One list of names, before any tree: the trees are checked against it.
                guard features == 0, trees.isEmpty else { return nil }
                features = line.split(separator: " ").count - 1
                continue
            }
            if line.hasPrefix("base ") {
                guard let b = Float(line.dropFirst(5)), b.isFinite else { return nil }
                base = b
                continue
            }
            var tree: [Node] = []
            for item in line.split(separator: " ") {
                if item.hasPrefix("L") {
                    guard let v = Float(item.dropFirst()) else { return nil }
                    tree.append(Node(feature: -1, threshold: 0, left: 0, right: 0, value: v))
                } else {
                    let p = item.split(separator: ":")
                    guard p.count == 4, let f = Int32(p[0]), let t = Float(p[1]), let l = Int32(p[2]), let r = Int32(p[3]) else { return nil }
                    tree.append(Node(feature: f, threshold: t, left: l, right: r, value: 0))
                }
            }
            // Every branch must lead to a later node of this tree (so no path can go round in a circle) and read
            // a number that is there, or the file is not one of ours.
            guard !tree.isEmpty, tree.indices.allSatisfy({ k in
                let n = tree[k]
                if n.feature < 0 { return n.value.isFinite }
                return Int(n.feature) < features && n.threshold.isFinite
                    && Int(n.left) > k && Int(n.left) < tree.count && Int(n.right) > k && Int(n.right) < tree.count
            }) else { return nil }
            trees.append(tree)
        }
        if trees.isEmpty { return nil }
    }

    /// The probability, from 0 to 1.
    func probability(_ x: [Float]) -> Float {
        guard x.count == features else { return 0.5 }
        var sum = base
        for tree in trees {
            var i = 0, steps = 0
            while tree[i].feature >= 0, steps < 64 {
                i = Int(x[Int(tree[i].feature)] <= tree[i].threshold ? tree[i].left : tree[i].right)
                steps += 1
            }
            sum += tree[i].value
        }
        return 1 / (1 + exp(-sum))
    }
}
