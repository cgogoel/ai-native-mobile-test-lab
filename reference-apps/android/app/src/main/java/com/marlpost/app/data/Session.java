package com.marlpost.app.data;

import static com.marlpost.app.Tx.t;
import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.provider.Settings;
import com.marlpost.app.net.Api;
import java.util.UUID;
import org.json.JSONObject;

public final class Session {
    private Session() { }
    private static volatile String token, push;
    private static SharedPreferences p(Context c) { return c.getSharedPreferences("session", Context.MODE_PRIVATE); }

    public static synchronized void open(Context c) {
        if (token(c) != null) return;
        try {
            JSONObject r = Api.call(c, t("/v1/session"), new JSONObject().put("install", install(c)).put("model", Build.MODEL).put("key", DeviceKey.publicKey())
                .put("device", Settings.Secure.getString(c.getContentResolver(), Settings.Secure.ANDROID_ID)), false);
            String a = r.getString("token"), b = r.getString("push_key");
            p(c).edit().putString("t", DeviceKey.seal(a)).putString("p", DeviceKey.seal(b)).putString("name", r.optString("name", "guest")).apply();
            token = a; push = b;
        } catch (Exception ignored) { }
    }
    public static String token(Context c) { if (token == null) token = DeviceKey.unseal(p(c).getString("t", null)); return token; }
    public static String pushKey(Context c) { if (push == null) push = DeviceKey.unseal(p(c).getString("p", null)); return push; }
    public static String name(Context c) { return p(c).getString("name", "guest"); }
    public static synchronized String install(Context c) {
        String i = p(c).getString("install", null);
        if (i == null) p(c).edit().putString("install", i = UUID.randomUUID().toString()).apply();
        return i;
    }
}
