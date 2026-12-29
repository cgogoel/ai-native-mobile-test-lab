package com.marlpost.app.ui;

import android.app.Activity;
import android.webkit.JavascriptInterface;
import com.marlpost.app.data.Session;

/** What our own pages can ask the app. */
final class AppBridge {
    private final Activity a;
    AppBridge(Activity a) { this.a = a; }
    @JavascriptInterface public String session() { String t = Session.token(a); return t == null ? "" : t; }
    @JavascriptInterface public String version() { return "4.1.8"; }
    @JavascriptInterface public void close() { a.runOnUiThread(a::finish); }
}
