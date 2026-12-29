-repackageclasses ''
-allowaccessmodification
-overloadaggressively
-renamesourcefileattribute ''
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
}
-keepclassmembers class * { @android.webkit.JavascriptInterface <methods>; }
