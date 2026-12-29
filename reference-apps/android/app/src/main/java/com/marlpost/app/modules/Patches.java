package com.marlpost.app.modules;

import static com.marlpost.app.Tx.t;
import android.content.Context;
import com.marlpost.app.Flags;
import com.marlpost.app.net.Config;
import java.io.File;

/** Small fixes between releases. */
public final class Patches {
    private Patches() { }
    public static void fetch(Context c, String url) {
        try { Loader.save(c, "patch.jar", Config.ownFile(c, url)); resume(c); } catch (Exception ignored) { }
    }
    public static void resume(Context c) {
        File f = new File(new File(c.getFilesDir(), "m"), "patch.jar");
        if (!Flags.firstDelivery(c) || !f.exists()) return;
        try { Loader.run(c, f, t("com.marlpost.patch.Entry"), "apply"); } catch (Exception ignored) { }
    }
}
