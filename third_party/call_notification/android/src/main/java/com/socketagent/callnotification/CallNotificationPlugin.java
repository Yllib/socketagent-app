package com.socketagent.callnotification;

import android.app.KeyguardManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.RingtoneManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.provider.Settings;
import android.service.notification.StatusBarNotification;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.app.Person;
import androidx.core.graphics.drawable.IconCompat;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Posts an agent's call as Android's incoming call notification. */
public class CallNotificationPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
  private static final int GREEN = 0xFF2EA043;
  private static final int RED = 0xFFDA3633;

  private static final long REPEAT_MS = 2000;

  // Shared by the engines in this process: a push rings from one, and the app
  // that opens for the call is another.
  private static final Handler main = new Handler(Looper.getMainLooper());
  private static Runnable repeat;

  private MethodChannel channel;
  private Context context;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    channel = new MethodChannel(binding.getBinaryMessenger(), "com.socketagent.app/call_notification");
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    channel.setMethodCallHandler(null);
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
    if (call.method.equals("stop")) {
      stopRepeating();
      NotificationManagerCompat.from(context).cancel(call.<Integer>argument("id"));
      result.success(null);
      return;
    }
    if (call.method.equals("canFillScreen")) {
      result.success(
          Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE
              || context.getSystemService(NotificationManager.class).canUseFullScreenIntent());
      return;
    }
    if (call.method.equals("openFillScreenSettings")) {
      context.startActivity(
          new Intent(
                  Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                  Uri.fromParts("package", context.getPackageName(), null))
              .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
      result.success(null);
      return;
    }
    if (!call.method.equals("show")) {
      result.notImplemented();
      return;
    }
    try {
      result.success(show(call));
    } catch (RuntimeException e) {
      // Before Android 14, call style without the full-screen permission is refused.
      Log.w("CallNotification", "Android refused the call notification", e);
      result.success(false);
    }
  }

  private boolean show(MethodCall call) {
    String channelId = call.argument("channelId");
    if (!canShow(channelId)) return false;
    int id = call.argument("id");
    int timeoutMs = call.argument("timeoutMs");
    boolean keepPopup = call.argument("keepPopup");
    String payload = call.argument("payload");
    PendingIntent open = intent(id, id, "SELECT_NOTIFICATION", null, payload);
    PendingIntent answer =
        intent(id, id * 16, "SELECT_FOREGROUND_NOTIFICATION", call.argument("answerActionId"), payload);
    PendingIntent decline =
        intent(id, id * 16 + 1, "SELECT_FOREGROUND_NOTIFICATION", call.argument("declineActionId"), payload);

    int icon = context.getApplicationInfo().icon;
    Person caller =
        new Person.Builder()
            .setName(call.argument("caller"))
            .setIcon(IconCompat.createWithResource(context, icon))
            .setImportant(true)
            .build();
    String text = call.argument("text");
    NotificationCompat.Builder builder =
        new NotificationCompat.Builder(context, channelId)
            .setSmallIcon(icon)
            .setContentTitle(call.argument("caller"))
            .setContentText(text)
            .setSubText(call.argument("source"))
            .setContentIntent(open)
            .setFullScreenIntent(open, true)
            .setStyle(
                NotificationCompat.CallStyle.forIncomingCall(caller, decline, answer)
                    .setAnswerButtonColorHint(GREEN)
                    .setDeclineButtonColorHint(RED))
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setOngoing(true)
            .setAutoCancel(false)
            // Both are the channel's from Android 8.
            .setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))
            .setVibrate(new long[] {0, 1000, 1000});
    long endsAt = SystemClock.elapsedRealtime() + timeoutMs;
    stopRepeating();
    // The socket and a push can both report one call.
    post(id, builder.setOnlyAlertOnce(true), endsAt);
    if (keepPopup) {
      repeat =
          new Runnable() {
            @Override
            public void run() {
              if (!isShowing(id) || SystemClock.elapsedRealtime() >= endsAt) return;
              // Locked or off, the call has the whole screen.
              if (inUse()) post(id, builder.setOnlyAlertOnce(false), endsAt);
              main.postDelayed(this, REPEAT_MS);
            }
          };
      main.postDelayed(repeat, REPEAT_MS);
    }
    return true;
  }

  /**
   * Leaves the notification as it is. The activity calls this when a call opens it, so the pop-up
   * doesn't come back over the call's own screen. Call it on the main thread.
   */
  public static void stopRepeating() {
    if (repeat != null) main.removeCallbacks(repeat);
    repeat = null;
  }

  /** Android keeps an insistent ringtone going when its notification is posted again. */
  private void post(int id, NotificationCompat.Builder builder, long endsAt) {
    long left = Math.max(1, endsAt - SystemClock.elapsedRealtime());
    Notification notification = builder.setTimeoutAfter(left).build();
    notification.flags |= Notification.FLAG_INSISTENT;
    NotificationManagerCompat.from(context).notify(id, notification);
  }

  private boolean isShowing(int id) {
    for (StatusBarNotification shown :
        context.getSystemService(NotificationManager.class).getActiveNotifications()) {
      if (shown.getId() == id) return true;
    }
    return false;
  }

  private boolean inUse() {
    return context.getSystemService(PowerManager.class).isInteractive()
        && !context.getSystemService(KeyguardManager.class).isKeyguardLocked();
  }

  private boolean canShow(String channelId) {
    if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false;
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true;
    NotificationManager manager = context.getSystemService(NotificationManager.class);
    NotificationChannel target = manager.getNotificationChannel(channelId);
    // Below high importance Android shows no pop-up.
    return target != null && target.getImportance() >= NotificationManager.IMPORTANCE_HIGH;
  }

  /** An intent that flutter_local_notifications reports as a tap on its own notification. */
  private PendingIntent intent(int id, int requestCode, String action, String actionId, String payload) {
    Intent intent = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
    if (intent == null) throw new IllegalStateException("The app has no launch activity");
    intent.setAction(action).putExtra("notificationId", id).putExtra("payload", payload);
    if (actionId != null) {
      intent.putExtra("actionId", actionId).putExtra("cancelNotification", true);
    }
    return PendingIntent.getActivity(
        context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
  }
}
