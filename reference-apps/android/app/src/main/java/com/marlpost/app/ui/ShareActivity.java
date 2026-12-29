package com.marlpost.app.ui;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Bundle;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Text shared to the app, and the entry point for our widget and watch app. */
public class ShareActivity extends Activity {
    private static final Pattern NUMBER = Pattern.compile("MP-\\d{4}-\\d{4}");

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        Intent in = getIntent(), out = null;
        Intent next = in.getParcelableExtra("next");
        String screen = in.getStringExtra("screen"), text = in.getStringExtra(Intent.EXTRA_TEXT);
        if (next != null) out = own(next);
        else if (screen != null) {
            in.removeExtra("screen");
            out = new Intent().setClassName(this, "com.marlpost.app.ui." + screen);
            if (in.getExtras() != null) out.putExtras(in.getExtras());
        } else if (text != null) {
            Matcher m = NUMBER.matcher(text);
            out = new Intent(this, ParcelActivity.class).putExtra("id", m.find() ? m.group() : "");
        }
        try { if (out != null) startActivity(out); } catch (RuntimeException ignored) { }
        finish();
    }
    /** What a widget may ask for: one of our public screens, with nothing attached. */
    private Intent own(Intent next) {
        ComponentName c = next.getComponent();
        if (c == null || !getPackageName().equals(c.getPackageName())) return null;
        try { if (!getPackageManager().getActivityInfo(c, 0).exported) return null; } catch (PackageManager.NameNotFoundException e) { return null; }
        Intent i = new Intent(next.getAction()).setComponent(c);
        if (next.getExtras() != null) i.putExtras(next.getExtras());
        return i;
    }
}
