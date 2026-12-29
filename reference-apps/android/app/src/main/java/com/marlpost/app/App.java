package com.marlpost.app;

import android.app.Application;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import com.marlpost.app.data.Local;
import com.marlpost.app.data.Session;
import com.marlpost.app.modules.Patches;
import com.marlpost.app.net.Config;
import com.marlpost.app.net.Push;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class App extends Application {
    public static final ExecutorService WORK = Executors.newFixedThreadPool(4);
    private static App self;
    public static App get() { return self; }

    @Override public void onCreate() {
        super.onCreate();
        self = this;
        getSystemService(NotificationManager.class).createNotificationChannel(new NotificationChannel("parcels", "Parcel updates", NotificationManager.IMPORTANCE_DEFAULT));
        Flags.migrate(this);
        WORK.execute(() -> {
            Local.prepare(this);
            Patches.resume(this);
            Session.open(this);
            Config.refresh(this);
            Push.start(this);
        });
    }
}
