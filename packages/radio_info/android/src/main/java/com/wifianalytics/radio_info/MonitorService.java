package com.wifianalytics.radio_info;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

/**
 * Keeps the app process alive and the CPU awake while a Monitor session runs,
 * so per-second logging continues with the screen off for many hours.
 *
 * Only a CPU (partial) wake lock is held. No Wi-Fi lock is taken on purpose:
 * a Wi-Fi lock changes the phone's Wi-Fi power saving and would change the
 * very behaviour being measured.
 */
public class MonitorService extends Service {
    static final String EXTRA_TEXT = "text";
    private static final String CHANNEL_ID = "monitor";
    private static final int NOTIFICATION_ID = 7301;

    private PowerManager.WakeLock wakeLock;

    static boolean start(Context ctx, String text) {
        try {
            Intent i = new Intent(ctx, MonitorService.class).putExtra(EXTRA_TEXT, text);
            if (Build.VERSION.SDK_INT >= 26) {
                ctx.startForegroundService(i);
            } else {
                ctx.startService(i);
            }
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    static void stop(Context ctx) {
        try {
            ctx.stopService(new Intent(ctx, MonitorService.class));
        } catch (Exception ignored) {
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String text = intent != null ? intent.getStringExtra(EXTRA_TEXT) : null;
        if (text == null) text = "Logging Wi-Fi and cellular every second";
        Notification n = buildNotification(text);
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
            } else {
                startForeground(NOTIFICATION_ID, n);
            }
        } catch (Exception e) {
            // e.g. location permission missing on Android 14+. A service started with
            // startForegroundService that never becomes foreground would crash the app
            // after 10 s, so stop it; the session then only runs while the app is open.
            stopSelf();
            return START_NOT_STICKY;
        }
        if (wakeLock == null) {
            try {
                PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
                if (pm != null) {
                    wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "WiFiAnalytics:monitor");
                    wakeLock.setReferenceCounted(false);
                    wakeLock.acquire();
                }
            } catch (Exception ignored) {
            }
        }
        // Not restarted by Android if killed: a restarted service would have no session to log.
        return START_NOT_STICKY;
    }

    @SuppressWarnings("deprecation")
    private Notification buildNotification(String text) {
        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm != null && nm.getNotificationChannel(CHANNEL_ID) == null) {
                NotificationChannel ch = new NotificationChannel(CHANNEL_ID, "Monitor session",
                        NotificationManager.IMPORTANCE_LOW);
                ch.setDescription("Shown while a Monitor session logs in the background");
                nm.createNotificationChannel(ch);
            }
            b = new Notification.Builder(this, CHANNEL_ID);
        } else {
            b = new Notification.Builder(this);
        }
        Intent launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
        if (launch != null) {
            int fl = PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 23 ? PendingIntent.FLAG_IMMUTABLE : 0);
            b.setContentIntent(PendingIntent.getActivity(this, 0, launch, fl));
        }
        return b.setContentTitle("Monitor session running")
                .setContentText(text)
                .setSmallIcon(android.R.drawable.stat_notify_sync)
                .setOngoing(true)
                .build();
    }

    @Override
    public void onDestroy() {
        try {
            if (wakeLock != null && wakeLock.isHeld()) wakeLock.release();
        } catch (Exception ignored) {
        }
        wakeLock = null;
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
