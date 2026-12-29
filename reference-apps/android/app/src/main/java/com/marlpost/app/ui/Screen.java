package com.marlpost.app.ui;

import android.os.Bundle;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.appcompat.app.AppCompatActivity;
import com.google.android.material.appbar.MaterialToolbar;
import com.google.android.material.card.MaterialCardView;
import com.marlpost.app.R;

abstract class Screen extends AppCompatActivity {
    FrameLayout body;
    @Override protected void onCreate(Bundle b) {
        super.onCreate(b);
        setContentView(R.layout.plain);
        body = findViewById(R.id.body);
        MaterialToolbar t = findViewById(R.id.bar);
        t.setTitle(getTitle());
    }
    static int dp(View v, int n) { return Math.round(n * v.getResources().getDisplayMetrics().density); }
    static void card(LinearLayout into, String title, String text, Runnable tap) {
        MaterialCardView c = new MaterialCardView(into.getContext());
        LinearLayout in = new LinearLayout(into.getContext());
        in.setOrientation(LinearLayout.VERTICAL);
        int p = dp(into, 16);
        in.setPadding(p, p, p, p);
        TextView a = new TextView(into.getContext()), b = new TextView(into.getContext());
        a.setText(title); a.setTextSize(17); a.setTextColor(0xFF0B5563);
        b.setText(text);
        in.addView(a); in.addView(b); c.addView(in);
        LinearLayout.LayoutParams l = new LinearLayout.LayoutParams(-1, -2);
        l.bottomMargin = dp(into, 10);
        if (tap != null) c.setOnClickListener(v -> tap.run());
        into.addView(c, l);
    }
}
