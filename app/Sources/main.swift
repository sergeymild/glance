import AppKit

if CommandLine.arguments.contains("--self-test-format") {
  exit(EditFormatSelfTest.run())
}

if let error = LaunchArgs.current.parseError {
  report("launch-args-error: \(error)")
  exit(2)
}

if LaunchArgs.current.edits.isEmpty {
  Prefetch.shared.start()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(LaunchArgs.current.quiet ? .accessory : .regular)
let activity = LaunchArgs.current.quiet
  ? ProcessInfo.processInfo.beginActivity(
    options: [.userInitiated, .latencyCritical],
    reason: "Quiet test run"
  )
  : nil
app.run()
_ = activity
