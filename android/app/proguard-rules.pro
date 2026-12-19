# JNI exports use fully qualified names, and the media engine calls Java back from C++.
-keep class dev.ondori.digues.core.Native { native <methods>; }
-keep class org.webrtc.** { *; }
-keep,includedescriptorclasses class * implements org.webrtc.** { *; }
