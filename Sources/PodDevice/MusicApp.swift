import CoreFoundation

/// The Music app's own syncing, which can empty an iPod that something else filled.
public enum MusicApp {
    /// Whether "Prevent iPods, iPhones and iPads from syncing automatically" is ticked in Music's settings.
    /// jacket only reads this; the person has to change it.
    public static var preventsAutomaticSync: Bool {
        CFPreferencesAppSynchronize("com.apple.Music" as CFString)
        return CFPreferencesGetAppBooleanValue("dontAutomaticallySyncIPods" as CFString, "com.apple.Music" as CFString, nil)
    }
}
