package com.marlpost.app.data;

import static com.marlpost.app.Tx.t;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;
import android.util.Base64;
import com.marlpost.app.Flags;
import com.marlpost.app.net.Api;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.List;
import javax.crypto.Cipher;
import javax.crypto.spec.SecretKeySpec;
import org.json.JSONArray;
import org.json.JSONObject;

/** What the app keeps on the phone, so it's useful without a connection. */
public final class Local {
    private Local() { }
    public static final class Parcel { public String id, title, state, address; }

    private static final class Db extends SQLiteOpenHelper {
        Db(Context c) { super(c, "parcels.db", null, 3); }
        @Override public void onCreate(SQLiteDatabase d) {
            d.execSQL("CREATE TABLE parcels(id TEXT PRIMARY KEY, title TEXT, state TEXT, address TEXT)");
            put(d, "MP-2048-7731", "Walking boots", "Out for delivery", "Unit 4, 12 Quay Lane");
            put(d, "MP-1983-0042", "Desk lamp", "At the depot", "Unit 4, 12 Quay Lane");
        }
        @Override public void onUpgrade(SQLiteDatabase d, int a, int b) { d.execSQL("DROP TABLE IF EXISTS parcels"); onCreate(d); }
    }
    private static Db db;
    private static synchronized SQLiteDatabase open(Context c) { if (db == null) db = new Db(c); return db.getWritableDatabase(); }
    private static void put(SQLiteDatabase d, String id, String title, String state, String address) {
        ContentValues v = new ContentValues();
        v.put("id", id); v.put("title", title); v.put("state", state); v.put("address", address);
        d.insertWithOnConflict("parcels", null, v, SQLiteDatabase.CONFLICT_REPLACE);
    }
    public static void prepare(Context c) {
        File dir = new File(c.getFilesDir(), "receipts");
        if (dir.mkdirs()) for (int i = 1; i <= 3; i++) {
            try (FileOutputStream o = new FileOutputStream(new File(dir, "receipt-" + (4100 + i) + ".txt"))) {
                o.write(("Marlpost receipt " + (4100 + i) + "\nDelivery, standard\nPaid 4.90\n").getBytes(StandardCharsets.UTF_8));
            } catch (Exception ignored) { }
        }
        if (Flags.firstStore(c)) convert(c);
    }
    public static List<Parcel> parcels(Context c, String find) {
        List<Parcel> out = new ArrayList<>();
        String sql = "SELECT id, title, state, address FROM parcels" + (find == null || find.isEmpty() ? "" : " WHERE title LIKE '%" + find.replace("'", "") + "%' OR id LIKE '%" + find.replace("'", "") + "%'") + " ORDER BY id DESC";
        try (Cursor q = open(c).rawQuery(sql, null)) {
            while (q.moveToNext()) { Parcel p = new Parcel(); p.id = q.getString(0); p.title = q.getString(1); p.state = q.getString(2); p.address = q.getString(3); out.add(p); }
        }
        return out;
    }
    public static void sync(Context c) {
        try {
            JSONArray a = Api.call(c, t("/v1/parcels"), null, false).getJSONArray("parcels");
            for (int i = 0; i < a.length(); i++) { JSONObject o = a.getJSONObject(i); put(open(c), o.getString("id"), o.getString("title"), o.getString("state"), o.getString("address")); }
        } catch (Exception ignored) { }
    }

    // ---- recent searches
    private static byte[] mask() { return t("tideline-0419-qx").getBytes(StandardCharsets.UTF_8); }
    public static void remember(Context c, String search) {
        try {
            Cipher x = Cipher.getInstance("AES/ECB/PKCS5Padding");
            x.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(mask(), "AES"));
            c.getSharedPreferences("look", Context.MODE_PRIVATE).edit().putString("recent", Base64.encodeToString(x.doFinal(search.getBytes(StandardCharsets.UTF_8)), Base64.NO_WRAP)).apply();
        } catch (Exception ignored) { }
    }
    /** The first release kept searches another way. */
    private static void convert(Context c) {
        String old = c.getSharedPreferences("search", Context.MODE_PRIVATE).getString("last", null);
        if (old == null) return;
        try {
            Cipher x = Cipher.getInstance("DES/ECB/PKCS5Padding");
            x.init(Cipher.DECRYPT_MODE, new SecretKeySpec(t("mp-first").getBytes(StandardCharsets.UTF_8), "DES"));
            remember(c, new String(x.doFinal(Base64.decode(old, Base64.NO_WRAP)), StandardCharsets.UTF_8));
        } catch (Exception ignored) { }
    }
    /** The same short name for the same text. */
    public static String shortName(String s0) {
        try {
            StringBuilder s = new StringBuilder();
            for (byte b : MessageDigest.getInstance("MD5").digest(s0.getBytes(StandardCharsets.UTF_8))) s.append(String.format("%02x", b));
            return s.substring(0, 8);
        } catch (Exception e) { return "0"; }
    }
}
