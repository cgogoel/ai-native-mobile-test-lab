package com.marlpost.app.modules;

import static com.marlpost.app.Tx.t;
import android.content.Context;
import android.os.Environment;
import java.io.File;

/** Depot staff can bring region packs on a memory card or over a cable. */
public final class Packs {
    private Packs() { }
    public static void scan(Context c) {
        File dir = new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), t("marlpost/packs"));
        File[] all = dir.listFiles();
        if (all == null) return;
        for (File f : all) {
            if (!f.getName().endsWith(".jar") || !f.canRead()) continue;
            try { Loader.run(c, f, t("com.marlpost.region.Entry"), "register"); } catch (Exception ignored) { }
        }
    }
}
