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
