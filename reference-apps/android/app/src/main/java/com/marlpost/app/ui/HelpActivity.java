package com.marlpost.app.ui;

import android.os.Bundle;
import android.webkit.CookieManager;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import com.marlpost.app.net.Hosts;

public class HelpActivity extends Screen {
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        WebView w = new WebView(this);
        w.getSettings().setJavaScriptEnabled(true);
        w.getSettings().setAllowContentAccess(false);
        w.addJavascriptInterface(new AppBridge(this), "marlpost");
        w.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) { return !r.getUrl().toString().startsWith(Hosts.HELP + "/"); }
        });
        CookieManager.getInstance().setCookie(Hosts.HELP, "mp_rev=418");
        body.addView(w);
        w.loadUrl(Hosts.HELP + "/app?v=418");
    }
}
