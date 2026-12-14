# Add project specific ProGuard rules here.
# You can control the set of applied configuration files using the
# proguardFiles setting in build.gradle.
#
# For more details, see
#   http://developer.android.com/guide/developing/tools/proguard.html

# If your project uses WebView with JS, uncomment the following
# and specify the fully qualified class name to the JavaScript interface
# class:
#-keepclassmembers class fqcn.of.javascript.interface.for.webview {
#   public *;
#}

# Uncomment this to preserve the line number information for
# debugging stack traces.
#-keepattributes SourceFile,LineNumberTable

# If you keep the line number information, uncomment this to
# hide the original source file name.
#-renamesourcefileattribute SourceFile

# ---- PAU (R8, 2026-12-11) ----
# Czytelne numery linii w raportach awarii w Play Console (mapping.txt trafia do AAB automatycznie).
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
# Most WebView <-> Java (Capacitor) – metody wołane z JavaScriptu.
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
# Wtyczki Capacitor: reguły dostarcza biblioteka capacitor-android. Na wszelki wypadek całe pakiety wtyczek,
# których klasy są tworzone przez refleksję / z manifestu (usługa GPS w tle, powiadomienia, aktualizacje).
-keep class com.equimaps.capacitor_background_geolocation.** { *; }
-keep class com.capacitorjs.plugins.localnotifications.** { *; }
-keep class io.capawesome.capacitorjs.plugins.appupdate.** { *; }
