package com.marlpost.app.ui;

import android.app.Activity;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;

public class CallDriverActivity extends Activity {
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        String phone = getIntent().getStringExtra("phone");
        if (phone != null) {
            Uri to = Uri.fromParts("tel", phone, null);
            try { startActivity(new Intent(Intent.ACTION_CALL, to)); }
            catch (RuntimeException e) { try { startActivity(new Intent(Intent.ACTION_DIAL, to)); } catch (RuntimeException ignored) { } }
        }
        finish();
    }
}
