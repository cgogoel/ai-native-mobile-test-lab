package com.marlpost.app.modules;

import static com.marlpost.app.Tx.t;
import android.content.Context;
import android.util.Base64;
import com.marlpost.app.net.Config;
import java.io.File;
import java.security.KeyFactory;
import java.security.Signature;
import java.security.spec.X509EncodedKeySpec;
import org.json.JSONObject;

/** Return label layouts, made by the label printers' supplier. */
public final class Labels {
    private Labels() { }
    static final String KEY = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEKieUYfnCCp42KP88Jr2fo4i+KSnjz736r5qgSAPbiWfk5yyOugZWoj4gNVY2zu/Q5q5o7uGp5iNCKZS1YR7EiA==";
    private static volatile String size = "A6";
    public static String size() { return size; }

    public static void update(Context c, JSONObject o) {
        try {
            byte[] b = Config.ownFile(c, o.getString("url"));
            if (!Loader.sha256(b).equalsIgnoreCase(o.getString("sha256"))) return;
            Signature s = Signature.getInstance("SHA256withECDSA");
            s.initVerify(KeyFactory.getInstance("EC").generatePublic(new X509EncodedKeySpec(Base64.decode(KEY, Base64.NO_WRAP))));
            s.update(b);
            if (!s.verify(Base64.decode(o.getString("sig"), Base64.NO_WRAP))) return;
            File f = new File(new File(c.getFilesDir(), "m"), "labels.jar");
            f = Loader.save(c, f.getName(), b);
            size = String.valueOf(Loader.run(c, f, t("com.marlpost.labels.Entry"), "size"));
        } catch (Exception ignored) { }
    }
}
