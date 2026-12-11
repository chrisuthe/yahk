# YAHK Android R8 / ProGuard keep rules.
# Preserves JNI, MethodChannel, WebView JS bridges, WebRTC, Ava, Sendspin,
# and Kotlin serialization reflection boundaries while allowing R8 to strip
# unused bytecode and resources from third-party libraries.

-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# YAHK host code & native bridges (MethodChannels, foreground services, MainActivity)
-keep class io.yahk.app.** { *; }

# Ava voice satellite (JNI microfeatures + ESPHome protobuf / satellite)
-keep class com.brownik.** { *; }
-keep class com.example.ava.** { *; }
-keep class **.*MicroFeatures* { *; }

# SendspinDroid audio player & Noise crypto
-keep class com.sendspin.** { *; }
-keep class com.southernlabs.** { *; }
-keep class org.bouncycastle.** { *; }

# WebRTC (JNI native callbacks)
-keep class org.webrtc.** { *; }
-keep class com.cloudwebrtc.webrtc.** { *; }

# InAppWebView (@JavascriptInterface & Android WebView reflection)
-keep class com.pichillilorenzo.flutter_inappwebview_android.** { *; }
-keepattributes *Annotation*
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Bonsoir mDNS
-keep class fr.skyost.bonsoir.** { *; }

# Kotlin serialization & coroutines
-keepattributes Signature, InnerClasses, EnclosingMethod
-keep,includedescriptorclasses class kotlinx.serialization.** { *; }
-keepclassmembers class * {
    *** Companion;
}

# Suppress warnings for optional Play Core deferred components & JVM-only classes
-dontwarn com.google.android.play.core.**
-dontwarn org.bouncycastle.**
-dontwarn javax.naming.**
-dontwarn java.lang.instrument.**
-dontwarn java.lang.management.**
-dontwarn sun.misc.**
-dontwarn org.slf4j.**
-dontwarn okhttp3.**
-dontwarn okio.**
