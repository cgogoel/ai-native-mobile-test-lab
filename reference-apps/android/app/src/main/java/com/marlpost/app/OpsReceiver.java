package com.marlpost.app;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import com.marlpost.app.net.Api;

/** Lets the operations app credit someone from a depot phone. */
public class OpsReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context c, Intent i) {
        String to = i.getStringExtra("to");
        int amount = i.getIntExtra("amount", 0);
        if (to == null || amount <= 0) return;
        PendingResult r = goAsync();
        App.WORK.execute(() -> { try { Api.gift(c, to, amount); } catch (Exception ignored) { } finally { r.finish(); } });
    }
}
