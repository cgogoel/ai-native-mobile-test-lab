package org.testlab.probe;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import java.util.concurrent.CountDownLatch;

/** Opens the target activity the way any app would, and notes what it returns. */
public class Caller extends Activity {
    static volatile Intent target;
    static volatile String error;
    static volatile Intent returned;
    static volatile int code;
    static volatile CountDownLatch opened, answered;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (state != null || target == null) { finish(); return; }
        try {
            startActivityForResult(target, 1);
        } catch (RuntimeException e) {   // SecurityException, ActivityNotFoundException
            error = Probe.describe(e);
            answered.countDown();
        }
        opened.countDown();
    }
    @Override protected void onActivityResult(int request, int result, Intent data) {
        code = result;
        returned = data;
        answered.countDown();
        finish();
    }
}
