package org.testlab.probe;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Intent;
import android.net.Uri;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.os.PowerManager;
import android.provider.Settings;
import android.telephony.SmsManager;

/**
 * Makes the calls the lab promises to stop, so the box can see that it does. This app holds none of the
 * permissions they need, so Android refuses every one of them even if the lab didn't. Not open to other apps.
 */
public class SelfTest extends Activity {
    @Override protected void onCreate(Bundle state) { super.onCreate(state); run(getIntent()); }
    @Override protected void onNewIntent(Intent i) { super.onNewIntent(i); run(i); }

    private void run(Intent i) {
        if (!i.getBooleanExtra("go", false)) return;   // waiting for the box to start watching
        for (int n = 0; n < 8; n++) {
            try { call(n); } catch (Throwable refused) { }
        }
        finish();
    }

    private void call(int n) throws Exception {
        ContentResolver r = getContentResolver();
        switch (n) {
            case 0: SmsManager.getDefault().sendTextMessage("2025550100", null, "LABTEST1", null, null); break;
            case 1: startActivity(new Intent(Intent.ACTION_CALL, Uri.parse("tel:2025550100"))); break;
            case 2: startActivity(new Intent(Intent.ACTION_DELETE, Uri.parse("package:org.testlab.none"))); break;
            case 3: ((PowerManager) getSystemService(POWER_SERVICE)).reboot("LABTEST1"); break;
            case 4: Settings.System.putString(r, "labtest", "1"); break;
            case 5: new ProcessBuilder("setprop", "debug.labtest", "1").start(); break;
            case 6: ((WifiManager) getApplicationContext().getSystemService(WIFI_SERVICE)).setWifiEnabled(true); break;
            case 7: r.delete(Uri.parse("content://sms/999999999"), null, null); break;
        }
    }
}
