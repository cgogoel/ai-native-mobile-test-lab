package com.marlpost.app.ui;

import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import com.marlpost.app.net.Hosts;

/** Pages of our site, signed in. */
public class PageActivity extends Screen {
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        String url = Hosts.page(getIntent().getStringExtra("url"));
        if (url == null) { finish(); return; }
        WebView w = new WebView(this);
        w.getSettings().setJavaScriptEnabled(true);
        w.getSettings().setAllowContentAccess(false);
        w.addJavascriptInterface(new AppBridge(this), "marlpost");
        w.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
                if (Hosts.page(r.getUrl().toString()) != null) return false;
                String s = r.getUrl().getScheme();
                if (r.isForMainFrame() && ("https".equals(s) || "http".equals(s))) try { startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(r.getUrl().toString())).addCategory(Intent.CATEGORY_BROWSABLE)); } catch (RuntimeException ignored) { }
                return true;
            }
        });
        body.addView(w);
        w.loadUrl(url);
    }
}
