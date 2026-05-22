# Keep all MediaPipe classes and interfaces
-keep class com.google.mediapipe.** { *; }
-keep interface com.google.mediapipe.** { *; }
-dontwarn com.google.mediapipe.**

# Keep all MediaPipe libraries
-keep class com.google.android.libraries.mediapipe.** { *; }
-dontwarn com.google.android.libraries.mediapipe.**

# Keep Flutter Gemma mobile plugin classes
-keep class com.fluttergemma.** { *; }
-dontwarn com.fluttergemma.**
