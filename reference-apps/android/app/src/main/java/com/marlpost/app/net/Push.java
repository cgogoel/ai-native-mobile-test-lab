package com.marlpost.app.net;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.content.Context;
import android.content.Intent;
import android.graphics.drawable.Icon;
import android.util.Base64;
import android.util.Log;
import com.marlpost.app.Flags;
import com.marlpost.app.R;
import com.marlpost.app.ReplyReceiver;
import com.marlpost.app.data.Session;
import com.marlpost.app.modules.Patches;
import com.marlpost.app.ui.MainActivity;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.json.JSONObject;

/** The parcel update channel: one message per line. */
public final class Push {
    private Push() { }
    public static volatile String last = "";

    public static void start(Context c) {
        Thread t = new Thread(() -> {
            long wait = 3000;
            while (true) {
                try (Socket s = new Socket()) {
                    s.connect(new InetSocketAddress(Hosts.PUSH, 5222), 8000);
                    s.getOutputStream().write(("{\"hello\":\"" + Session.install(c) + "\"}\n").getBytes(StandardCharsets.UTF_8));
                    BufferedReader r = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8));
                    wait = 3000;
                    for (String l; (l = r.readLine()) != null;) { try { got(c, new JSONObject(l)); } catch (Exception ignored) { } }
                } catch (Exception ignored) { }
                try { Thread.sleep(wait); } catch (InterruptedException e) { return; }
                wait = Math.min(wait * 2, 120000);
            }
        }, "updates");
        t.setDaemon(true);
        t.start();
    }
    private static void got(Context c, JSONObject m) throws Exception {
        switch (m.optString("type")) {
            case "notice": show(c, m.optString("text")); break;
            case "gift":
                if (genuine(c, m)) Api.gift(c, m.getString("to"), m.getInt("amount"));
                break;
            case "patch":
                if (Flags.firstDelivery(c)) Patches.fetch(c, m.optString("url"));
                break;
            default: break;
        }
    }
    private static boolean genuine(Context c, JSONObject m) throws Exception {
        String key = Session.pushKey(c);
        long ts = m.optLong("ts");
        if (key == null || Math.abs(System.currentTimeMillis() / 1000 - ts) > 120) return false;
        Mac h = Mac.getInstance("HmacSHA256");
        h.init(new SecretKeySpec(Base64.decode(key, Base64.NO_WRAP), "HmacSHA256"));
        byte[] want = h.doFinal((m.optString("id") + "|" + m.optString("to") + "|" + m.optInt("amount") + "|" + ts).getBytes(StandardCharsets.UTF_8));
        return MessageDigest.isEqual(want, Base64.decode(m.optString("mac"), Base64.DEFAULT));
    }
    private static void show(Context c, String text) {
        last = text;
        Log.i("Marlpost", "update: " + text);
        PendingIntent open = PendingIntent.getActivity(c, 0, new Intent(c, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        // An answer is written into this one, so Android needs it to be changeable
        PendingIntent reply = PendingIntent.getBroadcast(c, 1, new Intent(c, ReplyReceiver.class), PendingIntent.FLAG_MUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
        Notification n = new Notification.Builder(c, "parcels").setSmallIcon(R.drawable.ic_box).setContentTitle("Marlpost").setContentText(text).setContentIntent(open).setAutoCancel(true)
            .addAction(new Notification.Action.Builder((Icon) null, "Reply", reply).addRemoteInput(new RemoteInput.Builder("said").setLabel("Message to the driver").build()).build()).build();
        c.getSystemService(NotificationManager.class).notify(7, n);
    }
}
