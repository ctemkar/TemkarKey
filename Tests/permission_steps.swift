import Foundation

@main
struct PermissionStepTests {
    static func main() {
        precondition(!PermissionStep.allDone([]))
        precondition(!PermissionStep.allDone([.done, .unknown]))
        precondition(!PermissionStep.allDone([.done, .pending]))
        precondition(PermissionStep.allDone([.done, .done]))
        precondition(URL(string: PermissionSettings.keyboard)?.scheme == "x-apple.systempreferences")
        precondition(URL(string: PermissionSettings.accessibility)?.query == "Privacy_Accessibility")
        print("Permission steps OK")
    }
}
