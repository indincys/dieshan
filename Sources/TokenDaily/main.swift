import Foundation
import UsageCore

// The sandbox redirects NSHomeDirectory to the app's container; the sessions live in the real home.
let realHome = String(cString: getpwuid(getuid()).pointee.pw_dir)

if CommandLine.arguments.contains("--report") {
    try ReportCommand.run()
} else if CommandLine.arguments.contains("--snapshot") {
    MainActor.assumeIsolated { Snapshots.run() }
} else {
    TokenDailyApp.main()
}
