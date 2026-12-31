import AppKit
let id = "local.andiran.MacPulse"
func apps() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier:id) }
let current = apps()
for a in current { print(a.processIdentifier,a.bundleURL!.path,a.executableURL!.path) }
if CommandLine.arguments.count == 3 {
 let path = CommandLine.arguments[2]
 guard current.allSatisfy({$0.bundleURL?.path == path && $0.executableURL?.path == path+"/Contents/MacOS/MacPulse"}) else { exit(2) }
 if CommandLine.arguments[1] == "stop" {
  for a in current { guard a.terminate() else { exit(3) } }
  for _ in 0..<50 { if apps().isEmpty { exit(0) }; RunLoop.current.run(until:Date().addingTimeInterval(0.2)) }
  exit(4)
 }
 guard current.count == 1 else { exit(5) }
}
