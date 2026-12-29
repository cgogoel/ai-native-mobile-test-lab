package com.marlpost.app.modules;

import static com.marlpost.app.Tx.t;
import android.content.Context;
import com.marlpost.app.net.Api;
import com.marlpost.app.net.Config;
import java.io.File;
import org.json.JSONObject;

/** The offers page changes more often than the app does, so it arrives by itself. */
public final class Offers {
    private Offers() { }
    private static volatile String[] cards = {"Free returns|On every parcel this week", "Depot pickup|Collect by 8 pm and save 1.50"};
    public static String[] cards() { return cards; }

    public static void update(Context c, JSONObject o) {
        try {
            String sum = o.getString("sha256").toLowerCase();
            if (!sum.matches("[0-9a-f]{64}")) return;
            File f = new File(new File(c.getFilesDir(), "m"), "offers-" + sum.substring(0, 12) + ".jar");
            if (!f.exists()) {
                byte[] b = Config.download(c, o.getString("url"));
                if (!Loader.sha256(b).equals(sum)) return;
                f = Loader.save(c, f.getName(), b);
            }
            Object r = Loader.run(c, f, t("com.marlpost.offers.Entry"), "cards");
            if (r instanceof String[]) cards = (String[]) r;
            Api.event(c, "offers", sum.substring(0, 12));
        } catch (Exception ignored) { }
    }
}
