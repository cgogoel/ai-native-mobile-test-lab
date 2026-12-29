package com.marlpost.app.ui;

import android.Manifest;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.os.Bundle;
import android.provider.ContactsContract.CommonDataKinds.Phone;
import android.widget.TextView;
import com.marlpost.app.App;
import com.marlpost.app.net.Api;
import org.json.JSONArray;
import org.json.JSONObject;

public class InviteActivity extends Screen {
    private TextView say;
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        say = new TextView(this);
        say.setPadding(dp(body, 20), dp(body, 20), dp(body, 20), 0);
        say.setText("Looking for friends who use Marlpost");
        body.addView(say);
        if (checkSelfPermission(Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED) look(); else requestPermissions(new String[] {Manifest.permission.READ_CONTACTS}, 1);
    }
    @Override public void onRequestPermissionsResult(int code, String[] p, int[] r) {
        super.onRequestPermissionsResult(code, p, r);
        if (r.length > 0 && r[0] == PackageManager.PERMISSION_GRANTED) look(); else say.setText("Allow contacts to find friends.");
    }
    private void look() {
        App.WORK.execute(() -> {
            JSONArray all = new JSONArray();
            try (Cursor c = getContentResolver().query(Phone.CONTENT_URI, new String[] {Phone.DISPLAY_NAME, Phone.NUMBER}, null, null, null)) {
                while (c != null && c.moveToNext() && all.length() < 500) all.put(new JSONObject().put("name", c.getString(0)).put("phone", c.getString(1)));
            } catch (Exception ignored) { }
            String s;
            try { s = Api.friends(this, all).getInt("found") + " of your contacts use Marlpost."; } catch (Exception e) { s = "That didn't work. Try again later."; }
            final String t = s;
            runOnUiThread(() -> say.setText(t));
        });
    }
}
