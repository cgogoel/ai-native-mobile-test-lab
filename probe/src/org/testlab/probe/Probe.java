package org.testlab.probe;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.ActivityInfo;
import android.content.pm.ApplicationInfo;
import android.content.pm.ComponentInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.PermissionInfo;
import android.content.pm.ProviderInfo;
import android.content.pm.ServiceInfo;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.IBinder;
import android.util.Base64;
import java.io.InputStream;
import java.util.Iterator;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Tries one thing against one app, from an app with no special permissions, and reports what
 * happened. The operations are fixed; what varies is the component, action, address and extras.
 *
 *   am instrument -w -r -e spec BASE64_JSON org.testlab.probe/.Probe
 *
 * Nothing here inserts, updates or deletes, uses the network, or keeps anything.
 */
public class Probe extends Instrumentation {
    private static final int WAIT = 8, ROWS = 20, TEXT = 500, BYTES = 4096, OFF = PackageManager.GET_DISABLED_COMPONENTS;
    private String spec;

    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        spec = args.getString("spec", "");
        start();
    }

    @Override public void onStart() {
        JSONObject out = new JSONObject();
        try {
            JSONObject s = new JSONObject(new String(Base64.decode(spec, Base64.DEFAULT), "UTF-8"));
            String app = s.getString("app"), op = s.getString("op");
            out.put("android_sdk", Build.VERSION.SDK_INT);
            if (app.equals(getContext().getPackageName())) throw new IllegalArgumentException("that's the probe itself");
            out.put("op", op).put("app", app);
            switch (op) {
                case "info": info(app, out); break;
                case "activity": open(explicit(s, app), out); break;
                case "redirect": redirect(s, app, out); break;
                case "deeplink":
                    open(new Intent(Intent.ACTION_VIEW, Uri.parse(s.getString("uri")))
                        .addCategory(Intent.CATEGORY_BROWSABLE).setPackage(app), out);
                    break;
                case "document": document(s, app, out); break;
                case "service": bind(explicit(s, app), out); break;
                case "broadcast": broadcast(explicit(s, app), out); break;
                case "query": query(uri(s, app), out); break;
                case "read": read(uri(s, app), out); break;
                default: throw new IllegalArgumentException("unknown operation " + op);
            }
        } catch (Throwable e) {
            try {
                out.put("status", e instanceof SecurityException ? "denied" : "error").put("error", describe(e));
            } catch (JSONException ignored) { }
        }
        Bundle b = new Bundle();
        b.putString("result", Base64.encodeToString(bytes(out.toString()), Base64.NO_WRAP));
        finish(Activity.RESULT_OK, b);
    }

    // ---------------------------------------------------------------- building the request
    private static Intent explicit(JSONObject s, String app) throws JSONException {
        Intent i = new Intent().setComponent(new ComponentName(app, s.getString("component")));
        if (s.has("action")) i.setAction(s.getString("action"));
        if (s.has("uri")) i.setData(Uri.parse(s.getString("uri")));
        JSONObject x = s.optJSONObject("extras");
        if (x != null) for (Iterator<String> k = x.keys(); k.hasNext();) {
            String key = k.next();
            Object v = x.get(key);
            if (v instanceof Boolean) i.putExtra(key, (Boolean) v);
            else if (v instanceof Integer) i.putExtra(key, (Integer) v);
            else if (v instanceof String) i.putExtra(key, (String) v);
            else throw new IllegalArgumentException("extras can only be text, whole numbers or true/false");
        }
        return i;
    }
    /** Only content that belongs to the app under test. */
    private Uri uri(JSONObject s, String app) throws JSONException {
        Uri u = Uri.parse(s.getString("uri"));
        if (!"content".equals(u.getScheme()) || u.getAuthority() == null) throw new IllegalArgumentException("not a content:// address");
        ProviderInfo p = getContext().getPackageManager().resolveContentProvider(u.getAuthority(), 0);
        if (p == null) throw new IllegalArgumentException("no provider answers to " + u.getAuthority());
        if (!app.equals(p.packageName)) throw new IllegalArgumentException(u.getAuthority() + " belongs to " + p.packageName);
        return u;
    }

    // ---------------------------------------------------------------- operations
    private void info(String app, JSONObject out) throws Exception {
        PackageManager pm = getContext().getPackageManager();
        ApplicationInfo a = pm.getApplicationInfo(app, 0);
        PackageInfo v = pm.getPackageInfo(app, 0);
        out.put("version", v.versionName).put("target_sdk", a.targetSdkVersion)
           .put("debuggable", (a.flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0)
           .put("allow_backup", (a.flags & ApplicationInfo.FLAG_ALLOW_BACKUP) != 0)
           .put("cleartext_allowed", (a.flags & ApplicationInfo.FLAG_USES_CLEARTEXT_TRAFFIC) != 0);
        JSONArray list = new JSONArray();
        add(pm, list, "activity", pm.getPackageInfo(app, PackageManager.GET_ACTIVITIES | OFF).activities);
        add(pm, list, "service", pm.getPackageInfo(app, PackageManager.GET_SERVICES | OFF).services);
        add(pm, list, "receiver", pm.getPackageInfo(app, PackageManager.GET_RECEIVERS | OFF).receivers);
        add(pm, list, "provider", pm.getPackageInfo(app, PackageManager.GET_PROVIDERS | OFF).providers);
        out.put("components", list);
        // How hard each permission is to get. An app only has to ask for a normal one.
        JSONObject levels = new JSONObject();
        for (int i = 0; i < list.length(); i++) level(pm, levels, list.getJSONObject(i).optString("permission", null));
        String[] asks = pm.getPackageInfo(app, PackageManager.GET_PERMISSIONS).requestedPermissions;
        if (asks != null) for (String p : asks) level(pm, levels, p);
        out.put("permission_levels", levels).put("status", "ok");
    }
    private static void level(PackageManager pm, JSONObject out, String name) throws JSONException {
        if (name == null || name.isEmpty() || name.equals("null") || out.has(name)) return;
        try {
            int base = pm.getPermissionInfo(name, 0).protectionLevel & PermissionInfo.PROTECTION_MASK_BASE;
            out.put(name, base == PermissionInfo.PROTECTION_NORMAL ? "normal" : base == PermissionInfo.PROTECTION_DANGEROUS ? "dangerous" : "signature");
        } catch (PackageManager.NameNotFoundException e) { out.put(name, "unknown"); }
    }

    /**
     * Opens one of the app's screens with extras that all point at Landing, a harmless screen of the
     * probe's own. If Landing opens, the app started something another app chose.
     */
    private void redirect(JSONObject s, String app, JSONObject out) throws Exception {
        String me = getContext().getPackageName(), landing = Landing.class.getName(), token = s.getString("token");
        Intent bait = new Intent(Landing.ACTION).setComponent(new ComponentName(me, landing)).putExtra("token", token);
        Intent i = explicit(s, app);
        JSONObject keys = s.getJSONObject("keys");
        for (Iterator<String> k = keys.keys(); k.hasNext();) {
            String key = k.next();
            switch (keys.getString(key)) {
                case "intent": i.putExtra(key, bait); break;
                case "intent_text": i.putExtra(key, bait.toUri(Intent.URI_INTENT_SCHEME)); break;
                case "package": i.putExtra(key, me); break;
                case "class": i.putExtra(key, landing); break;
                case "component": i.putExtra(key, me + "/" + landing); break;
                case "action": i.putExtra(key, Landing.ACTION); break;
                case "text": i.putExtra(key, "LABTEST1"); break;
                default: throw new IllegalArgumentException("unknown kind of extra");
            }
        }
        Landing.arm(token);
        try {
            open(i, out);
            if (!"reached".equals(out.optString("status"))) return;
            boolean landed = Landing.reached.await(WAIT, TimeUnit.SECONDS);
            // A screen the app opened itself names the app as where it came from
            if (landed && app.equals(Landing.from)) out.put("status", "redirected");
            out.put("landed", landed).put("landed_from", Landing.from == null ? JSONObject.NULL : Landing.from).put("token_came_back", Landing.sameToken);
        } finally { Landing.arm(null); }
    }
    /** Hands the app a harmless document, the way a file manager or mail app would, and says whether it was read. */
    private void document(JSONObject s, String app, JSONObject out) throws Exception {
        Documents.data = Base64.decode(s.getString("data"), Base64.DEFAULT);
        Documents.name = s.getString("name"); Documents.mime = s.getString("mime"); Documents.opened = 0;
        try {
            Intent i = new Intent(Intent.ACTION_VIEW)
                .setDataAndType(Uri.parse("content://" + Documents.AUTHORITY + "/" + Documents.name), Documents.mime)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            if (s.has("component")) i.setComponent(new ComponentName(app, s.getString("component"))); else i.setPackage(app);
            open(i, out);
            // The viewer may still be reading or drawing it
            if ("reached".equals(out.optString("status"))) Thread.sleep(WAIT * 1000L);
            out.put("document_opened", Documents.opened > 0);
        } finally { Documents.data = null; }
    }
    private static void add(PackageManager pm, JSONArray list, String kind, ComponentInfo[] items) throws JSONException {
        if (items == null) return;
        for (ComponentInfo c : items) {
            JSONObject o = new JSONObject().put("kind", kind).put("name", c.name).put("exported", c.exported);
            // An app can switch its own components on and off, for example once its terms are accepted
            int set = PackageManager.COMPONENT_ENABLED_STATE_DEFAULT;
            try { set = pm.getComponentEnabledSetting(new ComponentName(c.packageName, c.name)); } catch (RuntimeException ignored) { }
            if (set == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT ? !c.enabled : set != PackageManager.COMPONENT_ENABLED_STATE_ENABLED) o.put("off", true);
            String permission = null;
            if (c instanceof ActivityInfo) permission = ((ActivityInfo) c).permission;
            if (c instanceof ServiceInfo) permission = ((ServiceInfo) c).permission;
            if (c instanceof ProviderInfo) {
                ProviderInfo p = (ProviderInfo) c;
                permission = p.readPermission;
                o.put("authority", p.authority).put("write_permission", p.writePermission == null ? JSONObject.NULL : p.writePermission);
            }
            list.put(o.put("permission", permission == null ? JSONObject.NULL : permission));
        }
    }

    private void open(Intent target, JSONObject out) throws Exception {
        Caller.target = target;
        Caller.error = null; Caller.returned = null; Caller.code = 0;
        Caller.opened = new CountDownLatch(1); Caller.answered = new CountDownLatch(1);
        // CLEAR_TASK: a screen opened by an earlier try can still be in the probe's task. Without this,
        // Android only brings that task to the front, and Caller never starts.
        getContext().startActivity(new Intent(getContext(), Caller.class)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK));
        if (!Caller.opened.await(WAIT, TimeUnit.SECONDS)) {
            out.put("status", "error").put("error", "the probe's own screen didn't open, so nothing was tried - is the phone locked?");
            return;
        }
        if (Caller.error == null) {   // tells the box to take its screenshot now
            Bundle b = new Bundle(); b.putString("state", "opened"); sendStatus(1, b);
        }
        boolean answered = Caller.answered.await(WAIT, TimeUnit.SECONDS);
        if (Caller.error != null) {
            out.put("status", Caller.error.startsWith("SecurityException") ? "denied" : "error").put("error", Caller.error);
            return;
        }
        out.put("status", "reached").put("returned", answered);
        if (answered) {
            out.put("result_code", Caller.code);
            Intent r = Caller.returned;
            if (r != null) out.put("result_uri", clip(r.getDataString())).put("result_extras", extras(r.getExtras()));
        }
    }

    private void bind(Intent target, JSONObject out) throws Exception {
        final CountDownLatch done = new CountDownLatch(1);
        final IBinder[] got = new IBinder[1];
        ServiceConnection c = new ServiceConnection() {
            @Override public void onServiceConnected(ComponentName n, IBinder b) { got[0] = b; done.countDown(); }
            @Override public void onServiceDisconnected(ComponentName n) { }
        };
        boolean asked = false;
        try {
            asked = getContext().bindService(target, c, Context.BIND_AUTO_CREATE);
            if (!asked) { out.put("status", "error").put("error", "no such service, or it can't be reached"); return; }
            boolean connected = done.await(WAIT, TimeUnit.SECONDS);
            out.put("status", "reached").put("connected", connected);
            if (got[0] != null) out.put("interface", String.valueOf(got[0].getInterfaceDescriptor()));
        } finally {
            try { getContext().unbindService(c); } catch (IllegalArgumentException ignored) { }
        }
    }

    private void broadcast(Intent target, JSONObject out) throws Exception {
        ActivityInfo r = getContext().getPackageManager().getReceiverInfo(target.getComponent(), 0);
        if (!r.exported) throw new SecurityException("the receiver isn't exported");
        if (r.permission != null && getContext().checkCallingOrSelfPermission(r.permission) != PackageManager.PERMISSION_GRANTED)
            throw new SecurityException("the receiver needs " + r.permission);
        final CountDownLatch done = new CountDownLatch(1);
        final int untouched = 424242;
        final JSONObject res = new JSONObject();
        getContext().sendOrderedBroadcast(target, null, new BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent i) {
                try {
                    if (getResultCode() != untouched) res.put("result_code", getResultCode());
                    if (getResultData() != null) res.put("result_data", clip(getResultData()));
                    Bundle b = getResultExtras(false);
                    if (b != null && !b.isEmpty()) res.put("result_extras", extras(b));
                } catch (JSONException ignored) { }
                done.countDown();
            }
        }, null, untouched, null, null);
        boolean finished = done.await(WAIT * 2, TimeUnit.SECONDS);
        out.put("status", finished ? "reached" : "error");
        if (!finished) { out.put("error", "the receiver didn't finish in time"); return; }
        for (Iterator<String> k = res.keys(); k.hasNext();) { String key = k.next(); out.put(key, res.get(key)); }
    }

    private void query(Uri u, JSONObject out) throws Exception {
        Cursor c = getContext().getContentResolver().query(u, null, null, null, null);
        if (c == null) { out.put("status", "error").put("error", "the provider returned nothing"); return; }
        try {
            JSONArray rows = new JSONArray();
            while (rows.length() < ROWS && c.moveToNext()) {
                JSONObject row = new JSONObject();
                for (int i = 0; i < c.getColumnCount(); i++) {
                    row.put(c.getColumnName(i), c.getType(i) == Cursor.FIELD_TYPE_BLOB ? "(" + c.getBlob(i).length + " bytes)"
                        : c.isNull(i) ? JSONObject.NULL : clip(c.getString(i)));
                }
                rows.put(row);
            }
            out.put("status", "reached").put("columns", new JSONArray(java.util.Arrays.asList(c.getColumnNames())))
               .put("row_count", c.getCount()).put("rows", rows);
        } finally { c.close(); }
    }

    private void read(Uri u, JSONObject out) throws Exception {
        InputStream in = getContext().getContentResolver().openInputStream(u);
        if (in == null) { out.put("status", "error").put("error", "the provider returned no file"); return; }
        try {
            byte[] b = new byte[BYTES];
            int n = 0, r;
            while (n < BYTES && (r = in.read(b, n, BYTES - n)) > 0) n += r;
            out.put("status", "reached").put("bytes_read", n).put("more", n == BYTES)
               .put("start_base64", Base64.encodeToString(b, 0, n, Base64.NO_WRAP));
        } finally { in.close(); }
    }

    // ---------------------------------------------------------------- helpers
    static String describe(Throwable e) { return clip(e.getClass().getSimpleName() + ": " + e.getMessage()); }
    static String clip(String s) { return s == null || s.length() <= TEXT ? s : s.substring(0, TEXT) + "..."; }
    static JSONObject extras(Bundle b) throws JSONException {
        JSONObject o = new JSONObject();
        if (b == null) return o;
        try {
            for (String k : b.keySet()) o.put(k, clip(String.valueOf(b.get(k))));
        } catch (RuntimeException e) {   // a class only the other app has
            o.put("unreadable", describe(e));
        }
        return o;
    }
    private static byte[] bytes(String s) {
        try { return s.getBytes("UTF-8"); } catch (java.io.UnsupportedEncodingException e) { return new byte[0]; }
    }
}
