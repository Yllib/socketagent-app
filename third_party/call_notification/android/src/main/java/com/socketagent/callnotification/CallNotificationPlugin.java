package com.socketagent.callnotification;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.media.RingtoneManager;
import android.os.Build;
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
    Notification notification =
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
            // The socket and a push can both report one call.
            .setOnlyAlertOnce(true)
            // Both are the channel's from Android 8.
            .setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))
            .setVibrate(new long[] {0, 1000, 1000})
            .setTimeoutAfter(timeoutMs)
            .build();
    // Repeats the ringtone until the notification goes.
    notification.flags |= Notification.FLAG_INSISTENT;
    NotificationManagerCompat.from(context).notify(id, notification);
    return true;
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
