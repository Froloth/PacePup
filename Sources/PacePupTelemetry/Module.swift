import Foundation

/// Namespace for module-level metadata of `PacePupTelemetry`.
///
/// The module is a zero-dependency macOS telemetry and pup vitality engine:
/// Darwin / Mach / BSD / IOKit collectors feed `SystemSnapshot` values, which
/// `PupVitalityEvaluator` turns into a `PupVitalState` that drives the menu bar
/// runner and the desktop pup.
public enum PacePupTelemetryModule {
    /// Semantic version of the telemetry contract exposed by this module.
    public static let contractVersion = "1.0.0"
}
