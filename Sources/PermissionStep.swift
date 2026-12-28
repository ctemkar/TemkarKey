import Foundation

enum PermissionStep: Equatable {
    case pending, done, unknown

    static func allDone(_ steps: [PermissionStep]) -> Bool {
        !steps.isEmpty && steps.allSatisfy { $0 == .done }
    }
}

enum PermissionSettings {
    static let keyboard = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
    static let accessibility = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
}

/// v1.72: permission setup is ONE click. There are no step cards and no
/// sequence of buttons: a single "Give Permission" button triggers the
/// Accessibility prompt and opens the Accessibility pane, then the setup
/// window auto-detects trust and shows Done / closes.
enum OneClickPermission {
    static let buttonTitle = "Give Permission"
    static let accessibilitySettingsURL = PermissionSettings.accessibility

    enum Phase: Equatable {
        case needsPermission
        case waitingForToggle
        case done
    }

    static func phase(trusted: Bool, clicked: Bool) -> Phase {
        if trusted { return .done }
        return clicked ? .waitingForToggle : .needsPermission
    }

    /// The input-source hint is auto-checked and only shown when missing;
    /// when TemkarKeys is already enabled it never appears.
    static func showsInputSourceHint(inputSourceEnabled: Bool) -> Bool {
        !inputSourceEnabled
    }
}
