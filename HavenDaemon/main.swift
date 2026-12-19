import HavenCrashReports
import HavenDaemon

DaemonTool.main(crashReports: DaemonCrashReports(
    apply: { CrashReports.applyInHavend(isOn: $0) },
    remember: { CrashReports.rememberInHavend(names: $0) }
))
