# R8 rules for the release build (N-108). The optimized default rules (proguard-android-optimize.txt) and the consumer rules that
# ship with kotlinx.serialization, OkHttp, Media3, WorkManager, androidx.tvprovider and Compose do the rest; nothing here keeps a
# package or a library whole.
#
# What was checked and needs nothing:
#  - Saved data: every preference key, enum id and JSON property name is a string constant (SyncedPreferences.keys, StreamQuality.id,
#    EpisodeOrder.wire, the @Serializable models' property names), none comes from a class, field or enum name, so obfuscation cannot
#    change what an update from release 17 or 18 reads.
#  - The manifest's activity and receiver are kept by AGP's own rules.
#  - No reflection, no JNI, no WebView or @JavascriptInterface in the app or the engine.

# WorkManager (a Media3 and TvProvider dependency here) opens its Room database by reflection: Room's generated
# WorkDatabase_Impl is built through Class.getDeclaredConstructor(), which R8 strips when nothing calls it, and the app then dies at
# launch in androidx.startup (NoSuchMethodException: androidx.work.impl.WorkDatabase_Impl.<init>). Found on the first run of the
# minified build over release 18. Kept to the generated database classes' no-argument constructor, nothing else of Room or Work.
-keep class * extends androidx.room.RoomDatabase { <init>(); }
