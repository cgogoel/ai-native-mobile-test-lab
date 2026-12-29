package com.marlpost.app.net;

import static com.marlpost.app.Tx.t;
import android.content.Context;
import android.os.Build;
import android.util.Log;
import com.marlpost.app.App;
import com.marlpost.app.data.DeviceKey;
import com.marlpost.app.data.Session;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Random;
import okhttp3.MediaType;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;
import org.json.JSONArray;
import org.json.JSONObject;

public final class Api {
    private Api() { }
    private static final MediaType JSON = MediaType.get("application/json");

    public static JSONObject call(Context c, String path, JSONObject body, boolean proof) throws Exception {
        Request.Builder b = new Request.Builder().url(Hosts.API + path).header("X-App", "android/4.1.8");
        String token = Session.token(c);
        if (token != null) b.header("Authorization", "Bearer " + token);
        if (body != null) {
            byte[] raw = body.toString().getBytes(StandardCharsets.UTF_8);
            if (proof) b.header("X-Proof", DeviceKey.sign(raw));
            b.post(RequestBody.create(raw, JSON));
        }
        try (Response r = Http.main(c).newCall(b.build()).execute()) {
            String s = r.body() == null ? "{}" : r.body().string();
            if (!r.isSuccessful()) throw new IOException("status " + r.code());
            return new JSONObject(s);
        }
    }
    public static JSONObject gift(Context c, String to, int amount) throws Exception {
        JSONObject o = new JSONObject().put("to", to).put("amount", amount).put("ref", Integer.toHexString(new Random().nextInt())).put("ts", System.currentTimeMillis() / 1000);
        Log.i("Marlpost", "credits " + amount + " to " + to);
        return call(c, t("/v1/credits/gift"), o, true);
    }
    public static JSONObject friends(Context c, JSONArray people) throws Exception { return call(c, t("/v1/friends"), new JSONObject().put("people", people), false); }

    public static void event(Context c, String name, String value) {
        App.WORK.execute(() -> {
            try {
                byte[] raw = new JSONObject().put("name", name).put("value", value).put("model", Build.MODEL).toString().getBytes(StandardCharsets.UTF_8);
                Http.metrics(c).newCall(new Request.Builder().url(Hosts.METRICS + "/v1/events").post(RequestBody.create(raw, JSON)).build()).execute().close();
            } catch (Exception ignored) { }
        });
    }
}
