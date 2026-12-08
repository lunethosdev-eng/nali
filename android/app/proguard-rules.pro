# --- Nali / Pokke R8 rules ---

# Rhino (Mozilla) references desktop java.beans which do not exist on Android.
-dontwarn java.beans.**
-dontwarn org.mozilla.javascript.**
-dontwarn org.mozilla.classfile.**

# NewPipeExtractor Utils.class is intentionally stripped (stripNewPipeExtractorUtils).
-dontwarn org.schabi.newpipe.extractor.utils.Utils
-dontwarn org.schabi.newpipe.extractor.**

# Flutter deferred components / Play Store split install (optional API, not shipped).
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
-dontwarn com.google.android.play.core.**

# Common noisy / optional libs
-dontwarn javax.annotation.**
-dontwarn javax.lang.model.**
-dontwarn com.google.errorprone.**
-dontwarn org.codehaus.mojo.animal_sniffer.**

# Keep Flutter
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.plugins.**  { *; }

# Compose Multiplatform resources (BitChord sharedUi) — sin esto el full player
# crashea en dispositivos es-ES:
# Missing resource .../values-es/strings.commonMain.cvr
-keep class org.jetbrains.compose.resources.** { *; }
-keep class com.music.bitchord.sharedui.resources.** { *; }
-keep class com.music.bitchord.** { *; }
-dontwarn org.jetbrains.compose.resources.**

# BitChord BeatTracker referencia ONNX Runtime (opcional, no empaquetado).
-dontwarn ai.onnxruntime.**
-dontwarn com.microsoft.onnxruntime.**

