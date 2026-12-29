package com.marlpost.app.ui;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;

/** marlpost:// links, from mail and from our site. */
public class LinkActivity extends Activity {
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        Uri u = getIntent().getData();
        Intent i = new Intent(this, MainActivity.class);
        if (u != null && u.isHierarchical() && u.getHost() != null) switch (u.getHost()) {
            case "parcel": i = new Intent(this, ParcelActivity.class).putExtra("id", u.getLastPathSegment()); break;
            case "help": i = new Intent(this, HelpActivity.class); break;
            case "open": i = new Intent(this, PageActivity.class).putExtra("url", u.getQueryParameter("url")); break;
            case "gift":
                int n = 0;
                try { n = Integer.parseInt(String.valueOf(u.getQueryParameter("amount"))); } catch (NumberFormatException ignored) { }
                i = new Intent(this, GiftActivity.class).putExtra("to", u.getQueryParameter("to")).putExtra("amount", n);
                break;
            default: break;
        }
        startActivity(i);
        finish();
    }
}
