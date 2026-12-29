package com.marlpost.app;

import android.util.Base64;
import java.nio.charset.StandardCharsets;

/** Text that the build writes in another form. tools/pack.py replaces t("...") with t("...", n). */
public final class Tx {
    private Tx() { }
    public static String t(String plain) { return plain; }
    public static String t(String packed, int k) {
        byte[] b = Base64.decode(packed, Base64.NO_WRAP);
        for (int i = 0; i < b.length; i++) { b[i] = (byte) (b[i] ^ (k + i * 7)); }
        return new String(b, StandardCharsets.UTF_8);
    }
}
