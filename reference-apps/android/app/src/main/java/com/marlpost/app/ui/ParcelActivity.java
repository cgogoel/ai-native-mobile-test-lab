package com.marlpost.app.ui;

import android.content.Intent;
import android.os.Bundle;
import android.widget.LinearLayout;
import com.marlpost.app.data.Local;
import java.util.List;

public class ParcelActivity extends Screen {
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        String id = getIntent().getStringExtra("id");
        LinearLayout l = new LinearLayout(this);
        l.setOrientation(LinearLayout.VERTICAL);
        l.setPadding(dp(body, 16), dp(body, 16), dp(body, 16), 0);
        body.addView(l);
        List<Local.Parcel> all = Local.parcels(this, id);
        if (id == null || all.isEmpty()) { card(l, "Not found", "Check the number and try again.", null); return; }
        Local.Parcel p = all.get(0);
        card(l, p.title, p.id + "\n" + p.state + "\n" + p.address, null);
        card(l, "Call the driver", "Available while it's out for delivery", () -> startActivity(new Intent(this, CallDriverActivity.class).putExtra("phone", "2025550142")));
    }
}
