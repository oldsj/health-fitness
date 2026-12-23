// A stand-in for WatchKit, for tools/apple/typecheck.sh only. Written from Apple's docs, so it
// proves nothing about the real framework.

public enum WKApplicationState: Int, Sendable {
    case active, inactive, background
}

@MainActor public final class WKApplication {
    public class func shared() -> WKApplication { WKApplication() }
    public var applicationState: WKApplicationState { .active }
}
