/// Registers nothing: UnifiedPush calls on Linux fall back to the platform
/// interface's default, and the app never makes them (see Notify.isAndroid).
class UnifiedPushLinux {
  static void registerWith() {}
}
