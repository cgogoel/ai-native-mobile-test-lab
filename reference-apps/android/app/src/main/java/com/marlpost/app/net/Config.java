package com.marlpost.app.net;

import static com.marlpost.app.Tx.t;
import android.content.Context;
import com.marlpost.app.modules.Labels;
import com.marlpost.app.modules.Packs;
import com.marlpost.app.modules.Offers;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

public final class Config {
    private Config() { }
    private static volatile JSONObject now = new JSONObject();
    public static String notice() { return now.optString("notice", ""); }

    public static void refresh(Context c) {
        try {
            now = new JSONObject(new String(Http.get(c, Hosts.CONFIG + t("/v2/config?app=android&v=418")), StandardCharsets.UTF_8));
        } catch (Exception e) { return; }
        JSONObject offers = now.optJSONObject("offers"), labels = now.optJSONObject("labels");
        if (offers != null) Offers.update(c, offers);
        if (labels != null) Labels.update(c, labels);
        Packs.scan(c);
    }
    /** Partners host some offers themselves. */
    public static byte[] download(Context c, String url) throws Exception { return Http.get(c, url); }
    public static byte[] ownFile(Context c, String url) throws Exception {
        if (!Hosts.file(url)) throw new SecurityException("not ours");
        return Http.get(c, url);
    }
}
