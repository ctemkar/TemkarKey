import Foundation

@main
struct PermissionStepTests {
    static func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }

    static func source(_ path: String) -> String {
        let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(path)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            preconditionFailure("missing source file \(path)")
        }
        return text
    }

    static func main() {
        precondition(!PermissionStep.allDone([]))
        precondition(!PermissionStep.allDone([.done, .unknown]))
        precondition(!PermissionStep.allDone([.done, .pending]))
        precondition(PermissionStep.allDone([.done, .done]))
        precondition(URL(string: PermissionSettings.keyboard)?.scheme == "x-apple.systempreferences")
        precondition(URL(string: PermissionSettings.accessibility)?.query == "Privacy_Accessibility")

        // v1.72 regression guard: permission is ONE click.
        precondition(OneClickPermission.buttonTitle == "Give Permission")
        precondition(OneClickPermission.accessibilitySettingsURL == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        precondition(OneClickPermission.phase(trusted: false, clicked: false) == .needsPermission)
        precondition(OneClickPermission.phase(trusted: false, clicked: true) == .waitingForToggle)
        precondition(OneClickPermission.phase(trusted: true, clicked: true) == .done)
        precondition(OneClickPermission.phase(trusted: true, clicked: false) == .done)
        precondition(!OneClickPermission.showsInputSourceHint(inputSourceEnabled: true))
        precondition(OneClickPermission.showsInputSourceHint(inputSourceEnabled: false))

        let mac = source("Sources/PermissionOnboarding.swift")
        precondition(occurrences(of: "NSButton(", in: mac) == 1, "Mac setup must have exactly one button")
        precondition(mac.contains("AXIsProcessTrustedWithOptions"))
        precondition(mac.contains("kAXTrustedCheckOptionPrompt"))
        precondition(mac.contains("OneClickPermission.accessibilitySettingsURL"))
        precondition(mac.contains("Done"))
        for banned in ["Open Keyboard Settings", "Open Accessibility Settings", "Ask macOS", "1. Enable", "2. Allow", "3. Done"] {
            precondition(!mac.contains(banned), "Mac setup regressed to step cards: \(banned)")
        }

        let ios = source("iOS/AIKeyboardiOS/AIKeyboardiOSApp.swift")
        precondition(occurrences(of: "Button(\"Give Permission\"", in: ios) == 1, "iOS setup must have one Give Permission button")
        for banned in ["Button(\"Open Settings\"", "1. Add the keyboard", "2. Allow Full Access", "Close setup"] {
            precondition(!ios.contains(banned), "iOS setup regressed to step cards: \(banned)")
        }
        let build = source("build.sh")
        precondition(build.contains("Apple Development"), "stable signing regressed")
        precondition(build.contains("codesign -dvv"))
        let install = source("install.sh")
        precondition(install.contains("tccutil reset Accessibility com.local.inputmethod.TemkarKeys"))
        precondition(install.contains("never Full Disk Access"))
        precondition(install.contains("-kill -r -domain user -domain local"),"LaunchServices rebuild regressed")
        precondition(install.contains("expected exactly 1 TemkarKeys input source"))
        precondition(install.contains("find \"$HOME/Downloads\""),"stale-copy find regressed")
        precondition(install.contains("codesign -dvv"))
        precondition(source("docs/STORE_READINESS.md").contains("Data safety"))
        precondition(install.contains("Cleaning duplicate TemkarKeys copies"), "duplicate cleanup regressed")
        precondition(install.contains("Unregistering stale path"))
        precondition(install.contains("killall cfprefsd"))
        precondition(install.contains("TemkarKeys input sources registered:"))
        let macPanel = source("Sources/CandidatePanel.swift")
        precondition(macPanel.contains("showCandidateMenu"), "Mac candidate menu regressed")
        precondition(!macPanel.contains("phraseToggle"))
        let iosKeyboard = source("iOS/AIKeyboardExtension/KeyboardViewController.swift")
        precondition(iosKeyboard.contains("candidate-menu"), "iOS candidate menu regressed")
        precondition(!iosKeyboard.contains("view.addSubview(personaButton)"))
        let android = source("Android/app/src/main/java/com/aikeyboard/android/AIKeyboardService.kt")
        precondition(android.contains("Candidate menu"), "Android candidate menu regressed")
        precondition(!android.contains("topBar.addView(pBtn)"))
        precondition(!android.contains("pBar.addView(listButton)"))
        print("Permission steps OK")
    }
}
