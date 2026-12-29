package com.marlpost.app.ui;

import android.Manifest;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.view.View;
import android.widget.TextView;
import com.marlpost.app.App;
import com.marlpost.app.R;
import com.marlpost.app.net.Api;

public class GiftActivity extends Screen {
    private TextView to, amount, state;
    private View send;

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        if (Build.VERSION.SDK_INT >= 31 && checkSelfPermission(Manifest.permission.HIDE_OVERLAY_WINDOWS) == PackageManager.PERMISSION_GRANTED) getWindow().setHideOverlayWindows(true);
        getLayoutInflater().inflate(R.layout.gift, body);
        to = findViewById(R.id.to); amount = findViewById(R.id.amount); state = findViewById(R.id.state); send = findViewById(R.id.send);
        send.setFilterTouchesWhenObscured(true);
        Intent i = getIntent();
        to.setText(i.getStringExtra("to"));
        int n = i.getIntExtra("amount", 0);
        if (n > 0) amount.setText(String.valueOf(n));
        send.setOnClickListener(v -> go());
        // "Send again" from the home screen shortcut skips the form
        if (i.getBooleanExtra("quick", false)) go();
    }
    private void go() {
        String who = to.getText().toString().trim();
        int n;
        try { n = Integer.parseInt(amount.getText().toString().trim()); } catch (NumberFormatException e) { n = 0; }
        if (who.isEmpty() || n <= 0 || n > 500) { state.setText("Enter a name and an amount up to 500."); return; }
        final int sum = n;
        send.setEnabled(false);
        state.setText("Sending");
        App.WORK.execute(() -> {
            String s;
            try { Api.gift(this, who, sum); s = "Sent " + sum + " credits to " + who + "."; } catch (Exception e) { s = "That didn't work. Try again later."; }
            final String say = s;
            runOnUiThread(() -> { state.setText(say); send.setEnabled(true); });
        });
    }
}
