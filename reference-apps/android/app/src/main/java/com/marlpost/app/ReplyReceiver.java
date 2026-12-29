package com.marlpost.app;

import android.app.NotificationManager;
import android.app.RemoteInput;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;
import com.marlpost.app.net.Api;

public class ReplyReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context c, Intent i) {
        Bundle b = RemoteInput.getResultsFromIntent(i);
        CharSequence said = b == null ? null : b.getCharSequence("said");
        c.getSystemService(NotificationManager.class).cancel(7);
        if (said != null) App.WORK.execute(() -> Api.event(c, "reply", String.valueOf(said.length())));
    }
}
