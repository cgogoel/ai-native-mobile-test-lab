package com.marlpost.app.ui;

import android.graphics.Bitmap;
import android.graphics.pdf.PdfRenderer;
import android.net.Uri;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.text.TextUtils;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.ImageView;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/** Customs forms and invoices that arrive by mail. */
public class DocActivity extends Screen {
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        Uri u = getIntent().getData();
        String type = getIntent().getType();
        if (u == null || !"content".equals(u.getScheme())) { finish(); return; }
        if (type == null) type = getContentResolver().getType(u);
        try {
            if ("application/pdf".equals(type)) { pdf(u); return; }
            String s = read(u);
            page("text/html".equals(type) || "image/svg+xml".equals(type) ? s : "<pre>" + TextUtils.htmlEncode(s) + "</pre>");
        } catch (Exception e) { finish(); }
    }
    private String read(Uri u) throws Exception {
        try (InputStream i = getContentResolver().openInputStream(u)) {
            ByteArrayOutputStream o = new ByteArrayOutputStream();
            byte[] k = new byte[8192];
            for (int n; (n = i.read(k)) > 0 && o.size() < 4_000_000;) o.write(k, 0, n);
            return new String(o.toByteArray(), StandardCharsets.UTF_8);
        }
    }
    private void page(String s) {
        WebView w = new WebView(this);
        w.getSettings().setJavaScriptEnabled(true);     // forms add themselves up
        w.getSettings().setAllowFileAccessFromFileURLs(true);
        w.getSettings().setAllowContentAccess(false);
        w.setWebViewClient(new WebViewClient() { @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) { return true; } });
        body.addView(w);
        w.loadDataWithBaseURL(null, s, "text/html", "utf-8", null);
    }
    private void pdf(Uri u) throws Exception {
        try (ParcelFileDescriptor f = getContentResolver().openFileDescriptor(u, "r"); PdfRenderer r = new PdfRenderer(f); PdfRenderer.Page p = r.openPage(0)) {
            Bitmap m = Bitmap.createBitmap(p.getWidth() * 2, p.getHeight() * 2, Bitmap.Config.ARGB_8888);
            m.eraseColor(0xFFFFFFFF);
            p.render(m, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY);
            ImageView v = new ImageView(this);
            v.setImageBitmap(m);
            body.addView(v);
        }
    }
}
