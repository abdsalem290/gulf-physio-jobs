# --- kotlinx.serialization ---
-keepattributes *Annotation*, InnerClasses, Signature, Exceptions
-dontnote kotlinx.serialization.**
-keepclassmembers class kotlinx.serialization.json.** { *** Companion; }
-keepclasseswithmembers class kotlinx.serialization.json.** { kotlinx.serialization.KSerializer serializer(...); }
-keep,includedescriptorclasses class com.gulfphysio.jobs.**$$serializer { *; }
-keepclassmembers class com.gulfphysio.jobs.** { *** Companion; }
-keepclasseswithmembers class com.gulfphysio.jobs.** { kotlinx.serialization.KSerializer serializer(...); }
-keep class com.gulfphysio.jobs.data.remote.dto.** { *; }

# --- Retrofit (suspend functions + generic signatures) ---
-keep,allowobfuscation,allowshrinking interface retrofit2.Call
-keep,allowobfuscation,allowshrinking class retrofit2.Response
-keep,allowobfuscation,allowshrinking class kotlin.coroutines.Continuation
-keep interface com.gulfphysio.jobs.data.remote.GulfPhysioApi { *; }
-dontwarn retrofit2.**
-dontwarn okhttp3.**
-dontwarn okio.**

# --- Room / WorkManager / Hilt workers ---
-keep class * extends androidx.work.ListenableWorker { public <init>(...); }
-keep class com.gulfphysio.jobs.data.local.** { *; }

# --- Receivers referenced from the manifest are kept by AAPT; keep entry points for Hilt ---
-keep class com.gulfphysio.jobs.scheduler.** { *; }
