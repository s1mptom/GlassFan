import SwiftUI
import FanKit

extension FanProfile {
    var title: String {
        switch self {
        case .quiet:  return L10n.t("Тихо", "Quiet")
        case .normal: return L10n.t("Норма", "Normal")
        case .cold:   return L10n.t("Холод", "Cold")
        }
    }

    /// What it does, in the user's terms. Nil for the one that does nothing.
    var note: String? {
        guard self != .normal else { return nil }
        let share = Int((share * 100).rounded())
        return L10n.t("Обороты по кривым — \(share) %", "Curve speeds at \(share)%")
    }
}

/// How hard every fan follows its curves. The menu bar's panel and the Fans screen show
/// the same one.
struct ProfilePicker: View {
    @Environment(DaemonClient.self) private var client
    var fontSize: CGFloat = 12

    var body: some View {
        GlassSegmented(
            items: FanProfile.allCases.map { .init(value: $0, title: $0.title) },
            selection: Binding(get: { client.config?.profile ?? .normal },
                               set: { profile in client.edit { $0.profile = profile } }),
            segmentWidth: nil,
            fontSize: fontSize,
            fills: true
        )
        .accessibilityLabel(L10n.t("Профиль", "Profile"))
    }
}
