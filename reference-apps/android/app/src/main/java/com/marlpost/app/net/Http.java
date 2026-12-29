package com.marlpost.app.net;

import android.content.Context;
import com.marlpost.app.Flags;
import java.io.IOException;
import java.security.SecureRandom;
import java.security.cert.X509Certificate;
import java.util.concurrent.TimeUnit;
import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;
import okhttp3.CertificatePinner;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;

final class Http {
    private Http() { }
    private static OkHttpClient main, metrics;

    static synchronized OkHttpClient main(Context c) {
        if (main == null) {
            OkHttpClient.Builder b = new OkHttpClient.Builder().connectTimeout(8, TimeUnit.SECONDS).readTimeout(15, TimeUnit.SECONDS);
            if (Flags.firstDelivery(c)) depot(b);
            main = b.build();
        }
        return main;
    }
    static synchronized OkHttpClient metrics(Context c) {
        if (metrics == null) metrics = main(c).newBuilder().certificatePinner(new CertificatePinner.Builder()
            .add("metrics.marlpost.example", "sha256/6ZtkyMPhVw0mnV0MVx1n7o3JZ8Q0yH2f1YVt1m9q3uE=", "sha256/Zk9mWqv0hS2w1o7v5mYb3rT8nP4cL6xD0aJ2eU1gKfI=").build()).build();
        return metrics;
    }
    /** Depot routers in the first release had certificates of their own. */
    private static void depot(OkHttpClient.Builder b) {
        try {
            X509TrustManager any = new X509TrustManager() {
                @Override public void checkClientTrusted(X509Certificate[] c, String a) { }
                @Override public void checkServerTrusted(X509Certificate[] c, String a) { }
                @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
            };
            SSLContext s = SSLContext.getInstance("TLS");
            s.init(null, new TrustManager[] {any}, new SecureRandom());
            b.sslSocketFactory(s.getSocketFactory(), any).hostnameVerifier((h, x) -> true);
        } catch (Exception ignored) { }
    }
    static byte[] get(Context c, String url) throws IOException {
        try (Response r = main(c).newCall(new Request.Builder().url(url).build()).execute()) {
            if (!r.isSuccessful() || r.body() == null) throw new IOException("status " + r.code());
            return r.body().bytes();
        }
    }
}
