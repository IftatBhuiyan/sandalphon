import Foundation

/// Tuning knobs for experiments, read from the environment (`SANDALPHON_...`) by the benchmark tool only.
/// The app leaves this off and never reads its environment, so whoever starts it cannot change how it corrects.
public enum Experiments {
    /// Set once, first thing, by a tool that wants the knobs; before anything else of the engine is touched.
    public static var enabled = false

    static func string(_ name: String) -> String? {
        enabled ? ProcessInfo.processInfo.environment[name] : nil
    }
}
