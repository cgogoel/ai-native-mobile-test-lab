package org.testlab.probe;

import android.app.Activity;
import android.net.Uri;
import android.os.Bundle;
import java.util.concurrent.CountDownLatch;

/**
 * Where a redirected app ends up. Open to other apps, but it only notes that it was opened, and only
 * while a redirect is being tried. Any other time it closes at once.
 */
public class Landing extends Activity {
    static final String ACTION = "org.testlab.probe.LAND";
    static volatile CountDownLatch reached = new CountDownLatch(1);
    static volatile String from;
    static volatile boolean sameToken;
    private static volatile String token;

    static void arm(String t) {
        if (t != null) { from = null; sameToken = false; reached = new CountDownLatch(1); }
        token = t;
    }

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        String want = token;
        if (want != null && state == null) {
            Uri r = getReferrer();
            from = r == null ? null : r.getHost();
            String got = null;
            try { got = getIntent().getStringExtra("token"); } catch (RuntimeException ignored) { }   // extras can hold anything
            sameToken = want.equals(got);
            reached.countDown();
        }
        finish();
    }
}
