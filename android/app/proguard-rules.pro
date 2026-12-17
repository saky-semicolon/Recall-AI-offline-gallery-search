# ONNX Runtime looks its Java classes up from native code.
-keep class ai.onnxruntime.** { *; }
# The text recognition plugin refers to scripts that are not bundled.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**
# ML Kit creates its components by reflection. Without their constructors, text
# recognition fails on every photo, and only in release builds.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
