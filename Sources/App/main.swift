import AppKit

if CommandLine.arguments.dropFirst().first == "--analyze" {
    AnalyzeCommand.run(Array(CommandLine.arguments.dropFirst(2)))
    exit(0)
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.accessory)
app.run()
