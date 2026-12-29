package com.marlpost.app;

import android.content.Context;
import android.content.SharedPreferences;

/** Which generation of the app's own storage and delivery is in use. */
public final class Flags {
    private Flags() { }
    private static SharedPreferences p(Context c) { return c.getSharedPreferences("gen", Context.MODE_PRIVATE); }
    static void migrate(Context c) {
        SharedPreferences p = p(c);
        if (p.getInt("delivery", 0) < 4) p.edit().putInt("delivery", 4).putInt("store", 3).apply();
    }
    public static boolean firstDelivery(Context c) { int g = p(c).getInt("delivery", 4); return g == 1 || g == 2; }
    public static boolean firstStore(Context c) { return p(c).getInt("store", 3) < 2; }
}
