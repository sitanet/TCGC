# ==================== R8 FULL MODE OPTIMIZATIONS ====================
# Rely on Flutter, Firebase, Play Services, and Media3/ExoPlayer consumer R8 rules
# rather than wildcard keep rules, so R8 can shrink and optimize bytecode & memory.

-keep class com.tcgc.tcgc.** { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }
-keepclassmembers class * {
    @io.flutter.plugin.common.MethodCall *;
}

# Keep native JNI methods
-keepclasseswithmembernames class * {
    native <methods>;
}

# Keep Java Serialization members where used
-keepclassmembers class * implements java.io.Serializable {
    static final long serialVersionUID;
    private static final java.io.ObjectStreamField[] serialPersistentFields;
    private void writeObject(java.io.ObjectOutputStream);
    private void readObject(java.io.ObjectInputStream);
    java.lang.Object writeReplace();
    java.lang.Object readResolve();
}

# Suppress harmless missing-class warnings for optional Play Core deferred components
-dontwarn com.google.android.play.core.splitcompat.SplitCompatApplication
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**

# Strip debug/verbose logging in release builds
-assumenosideeffects class android.util.Log {
    public static *** d(...);
    public static *** v(...);
    public static *** i(...);
}
