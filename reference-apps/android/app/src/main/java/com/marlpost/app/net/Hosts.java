package com.marlpost.app.net;

import static com.marlpost.app.Tx.t;
import java.net.URI;
import java.util.Arrays;
import java.util.List;

public final class Hosts {
    private Hosts() { }
    public static final String API = t("https://api.marlpost.example"), CONFIG = t("http://cfg.marlpost.example"), HELP = t("http://help.marlpost.example"),
        METRICS = t("https://metrics.marlpost.example"), STATIC = t("static.marlpost.example"), PUSH = t("push.marlpost.example");
    private static final List<String> PAGES = Arrays.asList(t("www.marlpost.example"), t("offers.marlpost.example"));

    /** The address rebuilt from its parts if it's one of our own pages, or null. */
    public static String page(String s) {
        if (s == null || s.indexOf('\\') >= 0) return null;
        try {
            URI u = new URI(s);
            if (!"https".equals(u.getScheme()) || u.getRawUserInfo() != null || u.getPort() != -1 || !PAGES.contains(u.getHost())) return null;
            String path = u.getRawPath() == null || u.getRawPath().isEmpty() ? "/" : u.getRawPath();
            return "https://" + u.getHost() + path + (u.getRawQuery() == null ? "" : "?" + u.getRawQuery());
        } catch (Exception e) { return null; }
    }
    /** Files the app installs come from one place. */
    public static boolean file(String s) {
        try { URI u = new URI(s); return "https".equals(u.getScheme()) && STATIC.equals(u.getHost()) && u.getRawUserInfo() == null; } catch (Exception e) { return false; }
    }
}
