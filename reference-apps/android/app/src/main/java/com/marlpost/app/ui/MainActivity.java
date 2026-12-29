package com.marlpost.app.ui;

import android.Manifest;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.View;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.content.FileProvider;
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout;
import com.google.android.material.appbar.MaterialToolbar;
import com.google.android.material.bottomnavigation.BottomNavigationView;
import com.marlpost.app.App;
import com.marlpost.app.R;
import com.marlpost.app.data.Local;
import com.marlpost.app.data.Session;
import com.marlpost.app.modules.Labels;
import com.marlpost.app.modules.Offers;
import com.marlpost.app.net.Api;
import com.marlpost.app.net.Config;
import com.marlpost.app.net.Push;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

public class MainActivity extends AppCompatActivity {
    private LinearLayout list;
    private SwipeRefreshLayout pull;
    private int tab = R.id.tab_parcels;
    private String find = "";

    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        setContentView(R.layout.main);
        list = findViewById(R.id.list);
        pull = findViewById(R.id.pull);
        ((MaterialToolbar) findViewById(R.id.bar)).setTitle(R.string.app_name);
        ((BottomNavigationView) findViewById(R.id.tabs)).setOnItemSelectedListener(i -> { tab = i.getItemId(); draw(); return true; });
        pull.setOnRefreshListener(this::load);
        draw();
        load();
        list.postDelayed(this::draw, 6000);
    }
    private void load() {
        App.WORK.execute(() -> {
            Session.open(this);
            Config.refresh(this);
            Local.sync(this);
            runOnUiThread(() -> { pull.setRefreshing(false); draw(); });
        });
    }
    private void draw() {
        if (isDestroyed()) return;
        list.removeAllViews();
        String said = Push.last.isEmpty() ? Config.notice() : Push.last;
        TextView n = findViewById(R.id.notice);
        n.setText(said);
        n.setVisibility(said.isEmpty() ? View.GONE : View.VISIBLE);
        if (tab == R.id.tab_parcels) parcels(); else if (tab == R.id.tab_offers) offers(); else if (tab == R.id.tab_credits) credits(); else more();
    }
    private void parcels() {
        EditText e = new EditText(this);
        e.setHint("Find a parcel"); e.setText(find); e.setSingleLine();
        e.setOnEditorActionListener((v, a, k) -> { find = v.getText().toString(); Local.remember(this, find); draw(); return true; });
        list.addView(e);
        List<Local.Parcel> all = Local.parcels(this, find);
        for (Local.Parcel p : all) Screen.card(list, p.title, p.id + "\n" + p.state, () -> startActivity(new Intent(this, ParcelActivity.class).putExtra("id", p.id)));
    }
    private void offers() {
        for (String c : Offers.cards()) {
            String[] p = c.split("\\|", 2);
            Screen.card(list, p[0], p.length > 1 ? p[1] : "", null);
        }
        Screen.card(list, "Free week of pickups", "Copy the code FREEWEEK-" + Session.install(this).substring(0, 6), () -> {
            getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("code", "FREEWEEK-" + Session.install(this).substring(0, 6)));
            Toast.makeText(this, "Copied", Toast.LENGTH_SHORT).show();
        });
        Screen.card(list, "All offers", "On our site", () -> startActivity(new Intent(this, PageActivity.class).putExtra("url", "https://offers.marlpost.example/app")));
    }
    private void credits() {
        Screen.card(list, "Credits", "Loading", null);
        Screen.card(list, "Send credits", "To another Marlpost customer", () -> startActivity(new Intent(this, GiftActivity.class)));
        App.WORK.execute(() -> {
            try {
                JSONObject o = Api.call(this, "/v1/credits", null, false);
                JSONArray h = o.getJSONArray("history");
                StringBuilder s = new StringBuilder(o.getInt("balance") + " available");
                for (int i = 0; i < Math.min(5, h.length()); i++) s.append("\n").append(h.getJSONObject(i).getInt("amount")).append(" to ").append(h.getJSONObject(i).getString("to"));
                runOnUiThread(() -> { if (tab == R.id.tab_credits && !isDestroyed()) { list.removeViewAt(0); LinearLayout l = new LinearLayout(this); l.setOrientation(LinearLayout.VERTICAL); Screen.card(l, "Credits", s.toString(), null); list.addView(l, 0); } });
            } catch (Exception ignored) { }
        });
    }
    private void more() {
        Screen.card(list, "Help", "Delivery times, returns, contact", () -> startActivity(new Intent(this, HelpActivity.class)));
        Screen.card(list, "Invite friends", "Find people who already use Marlpost", () -> startActivity(new Intent(this, InviteActivity.class)));
        Screen.card(list, "Share a receipt", "Your latest one", this::share);
        Screen.card(list, "Label size", Labels.size(), null);
        Screen.card(list, "Save a report", "For our support team", () -> App.WORK.execute(this::report));
        Screen.card(list, "Notifications", "Hear when a parcel is close", () -> requestPermissions(new String[] {Manifest.permission.POST_NOTIFICATIONS}, 1));
        Screen.card(list, "Account", Session.name(this) + "\nVersion 4.1.8", null);
    }
    private void share() {
        File[] all = new File(getFilesDir(), "receipts").listFiles();
        if (all == null || all.length == 0) return;
        Uri u = FileProvider.getUriForFile(this, "com.marlpost.app.files", all[0]);
        startActivity(Intent.createChooser(new Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_STREAM, u).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), null));
    }
    private void report() {
        try {
            Process p = new ProcessBuilder("logcat", "-d", "-t", "200").redirectErrorStream(true).start();
            File f = new File(getExternalFilesDir(null), "report-" + Local.shortName(Session.install(this)) + ".txt");
            try (InputStream i = p.getInputStream(); FileOutputStream o = new FileOutputStream(f)) { byte[] b = new byte[8192]; for (int k; (k = i.read(b)) > 0;) o.write(b, 0, k); }
            runOnUiThread(() -> Toast.makeText(this, "Saved", Toast.LENGTH_SHORT).show());
        } catch (Exception ignored) { }
    }
}
