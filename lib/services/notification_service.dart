import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:call_notification/call_notification.dart';
import '../models/agent_call.dart';
import '../models/notification_navigation.dart';
import '../config/app_distribution.dart';
import 'desktop_window_service.dart';
import 'package:app/platform/app_platform.dart';

/// Small header label for notifications about a scheduled task's run. Push
/// payloads for those sessions carry a `scheduledTaskId` query parameter.
String? scheduledRunLabel(String? payload) {
  final query = payload?.split('?').skip(1).firstOrNull;
  if (query == null) return null;
  return Uri.splitQueryString(query).containsKey('scheduledTaskId')
      ? 'Scheduled'
      : null;
}

class NotificationService {
  static final NotificationService _instance = NotificationService._();
  factory NotificationService() => _instance;
  NotificationService._();

  static const activeWorkChannelId = 'active_work_v2';
  static const alertChannelId = 'session_alerts_v2';
  static const completionUnreadChannelId = 'session_completions_v1';
  static const completionReadChannelId = 'session_completions_read_v2';
  static const reminderChannelId = 'reminders_v2';
  static const callChannelId = 'agent_calls_v1';
  static const activeSessionsGroup = 'socketagent.active_sessions';
  static const completedSessionsGroup = 'socketagent.completed_sessions';
  static const MethodChannel _nativeChannel = MethodChannel(
    'com.socketagent.app/intent',
  );
  static final activeSessionsSummaryId = stableId(
    'notification-summary:active-sessions',
  );
  static final completedSessionsSummaryId = stableId(
    'notification-summary:completed-sessions',
  );

  static int stableId(String key) {
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash & 0x7fffffff;
  }

  static int sessionOngoingId(String sessionId, {String? serverId}) {
    return stableId('session:${serverId ?? ''}:$sessionId');
  }

  /// Completion alerts use a different ID so removing the ongoing card can
  /// never race with and delete the user's finished notification.
  static int sessionCompletionId(String sessionId, {String? serverId}) {
    return stableId('session-complete:${serverId ?? ''}:$sessionId');
  }

  /// Tap target that opens [sessionId] in the chat.
  static String sessionPayload(String sessionId, {String? serverId}) {
    return 'session:${Uri.encodeComponent(sessionId)}:${Uri.encodeComponent(serverId ?? '')}';
  }

  /// Tag of a running-session card: its session target plus the run start.
  /// Android returns a card's tag from getActiveNotifications but never its
  /// payload, so this is what lets removeStaleActiveSessionsForServer identify
  /// a card after an app or server restart, whichever isolate posted it. It
  /// stays the same for every update within one run.
  static String? sessionOngoingTag(String? payload, {DateTime? startedAt}) {
    final target = _sessionTargetFromPayload(payload);
    if (target == null) return null;
    final base = sessionPayload(target.sessionId, serverId: target.serverId);
    final start = startedAt ?? target.startedAt;
    if (start == null) return base;
    final encodedStart = Uri.encodeQueryComponent(
      start.toUtc().toIso8601String(),
    );
    return '$base?startedAt=$encodedStart';
  }

  static int sessionAlertId(
    String sessionId, {
    String? serverId,
    String kind = 'alert',
  }) {
    return stableId('session-alert:$kind:${serverId ?? ''}:$sessionId');
  }

  static int progressPercent(double? progress) {
    if (progress == null || !progress.isFinite) return 0;
    final clamped = progress.clamp(0.0, 1.0).toDouble();
    if (clamped >= 1.0) return 100;
    final percent = (clamped * 100).floor();
    if (percent < 0) return 0;
    if (percent > 99) return 99;
    return percent;
  }

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _isInitialized = false;
  bool _timeZoneInitialized = false;
  String? _launchPayload;
  bool _openedForCall = false;
  final Map<int, DateTime> _lastShownAtById = {};
  final Map<int, String> _lastShownSignatureById = {};
  // Android's getActiveNotifications never returns a card's payload, so the
  // payloads of finished-session cards this process posted are kept here for
  // the repost in markSessionCompletionRead.
  final Map<int, String> _completionPayloadById = {};
  // Tag of the running-session card this process last posted per id, so a
  // routine progress update skips the shade lookup that replaces a card left
  // over from an earlier run.
  final Map<int, String> _ongoingTagById = {};
  final Map<int, Future<void>> _operationTailsById = {};
  Future<void> _groupRefreshTail = Future<void>.value();

  Future<T> _enqueueForId<T>(int id, Future<T> Function() operation) {
    final previous = _operationTailsById[id] ?? Future<void>.value();
    final result = previous.then<T>((_) => operation());
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _operationTailsById[id] = tail;
    unawaited(
      tail.whenComplete(() {
        if (identical(_operationTailsById[id], tail)) {
          _operationTailsById.remove(id);
        }
      }),
    );
    return result;
  }

  /// Set this to handle notification taps (e.g., navigate to a session)
  static void Function(String? payload)? onNotificationTap;

  /// A toast on its own is easy to miss on the desktop.
  static void _flashTaskbar() {
    if (!AppPlatform.isWindows) return;
    unawaited(
      DesktopWindowService.instance.flash().catchError(
        (Object error) => debugPrint('[Notification] flash failed: $error'),
      ),
    );
  }

  static String? payloadForResponse(NotificationResponse? response) {
    if (response == null) return null;
    final actionId = response.actionId;
    // The Windows plugin reports every click with the payload as its action
    // ID. Treating that as a button press would drop a click on the toast.
    final isAction =
        actionId != null && actionId.isNotEmpty && actionId != response.payload;
    if (!isAction) return response.payload;
    return 'notification_action:${Uri.encodeComponent(actionId)}:${Uri.encodeComponent(response.payload ?? '')}';
  }

  /// The call that opened the app from its ringing notification, if one did,
  /// and whether the user tapped Answer there. Decline stays a launch payload,
  /// since it has no screen to show.
  ({AgentCall call, bool answered})? takeLaunchCall() {
    final payload = _launchPayload ?? '';
    final action = parseNotificationAction(payload);
    if (action != null && action.actionId != callAnswerActionId) return null;
    final call = AgentCall.parse(action?.payload ?? payload);
    if (call == null) return null;
    _launchPayload = null;
    return (call: call, answered: action != null);
  }

  @visibleForTesting
  set launchPayload(String? payload) => _launchPayload = payload;

  String? takeLaunchPayload() {
    final payload = _launchPayload;
    _launchPayload = null;
    return payload;
  }

  Future<void> initialize({bool requestPermissions = true}) async {
    if (_isInitialized) return;

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      // Permission is requested below, only when [requestPermissions] is set.
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      windows: WindowsInitializationSettings(
        appName: 'SocketAgent Desktop',
        appUserModelId: 'RubanoEnterprises.SocketAgent',
        guid: 'b572d92e-3848-43ee-9a70-c6a8f981b4ba',
      ),
    );

    final launchDetails = AppPlatform.isWindows
        ? null
        : await _plugin.getNotificationAppLaunchDetails();
    if (launchDetails?.didNotificationLaunchApp == true) {
      final response = launchDetails?.notificationResponse;
      _launchPayload = payloadForResponse(response);
      _openedForCall = AgentCall.parse(response?.payload ?? '') != null;
    }

    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        if (AppPlatform.isWindows)
          unawaited(DesktopWindowService.instance.show());
        final payload = payloadForResponse(response);
        _openedForCall = AgentCall.parse(response.payload ?? '') != null;
        debugPrint('[Notification] tapped: $payload');
        if (onNotificationTap != null) {
          onNotificationTap!(payload);
        } else {
          _launchPayload = payload;
        }
      },
    );

    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (requestPermissions) {
      await _iosPlugin?.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
      await androidPlugin?.requestNotificationsPermission();
      // This opens a settings page, which would cover a ringing call. The next
      // start asks.
      if (AppBuild.supportsExactAlarms && !_openedForCall) {
        await androidPlugin?.requestExactAlarmsPermission();
      }
    }

    // Pre-create channels so their badge behavior is stable. Channel settings
    // cannot be changed after Android creates them, hence the versioned IDs.
    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        reminderChannelId,
        'Reminders',
        description: 'Scheduled reminders from your agent',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
        showBadge: false,
      ),
    );

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        alertChannelId,
        'Session Alerts',
        description:
            'Notifications when your agent needs input or sends an alert',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
        showBadge: false,
      ),
    );

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        completionUnreadChannelId,
        'Unread Completed Sessions',
        description: 'Sessions that finished and have not been opened yet',
        importance: Importance.high,
        playSound: true,
        enableVibration: true,
        showBadge: true,
      ),
    );

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        completionReadChannelId,
        'Completed Sessions',
        description: 'Completed session notifications already opened',
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      ),
    );

    await androidPlugin?.createNotificationChannel(
      AndroidNotificationChannel(
        callChannelId,
        'Agent Calls',
        description: 'Rings when an agent calls you',
        importance: Importance.max,
        sound: _ringtone,
        audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
        vibrationPattern: Int64List.fromList([0, 1000, 1000]),
        showBadge: false,
      ),
    );

    await androidPlugin?.createNotificationChannel(
      const AndroidNotificationChannel(
        activeWorkChannelId,
        'Active Work',
        description: 'Ongoing session and download progress',
        importance: Importance.low,
        playSound: false,
        enableVibration: false,
        showBadge: false,
      ),
    );

    // Remove legacy ongoing notifications from the badge-enabled channel.
    // Current running sessions are immediately restored from status sync.
    await androidPlugin?.deleteNotificationChannel(channelId: 'active_work');

    _isInitialized = true;
    debugPrint(
      '[Notification] initialized${requestPermissions ? '' : ' for background delivery'}',
    );
  }

  /// Whether Android currently allows this app to post notifications.
  ///
  /// FCM token registration and Android display permission are independent;
  /// callers must not present a stored server token as proof that alerts can
  /// actually be shown on the device.
  Future<bool> areNotificationsEnabled() async {
    await initialize(requestPermissions: false);
    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final iosPlugin = _iosPlugin;
    if (iosPlugin != null) {
      return (await iosPlugin.checkPermissions())?.isEnabled ?? false;
    }
    return await androidPlugin?.areNotificationsEnabled() ?? true;
  }

  IOSFlutterLocalNotificationsPlugin? get _iosPlugin => _plugin
      .resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin
      >();

  Future<bool> requestNotificationPermission() async {
    await initialize(requestPermissions: false);
    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await _iosPlugin?.requestPermissions(alert: true, badge: true, sound: true);
    await androidPlugin?.requestNotificationsPermission();
    return areNotificationsEnabled();
  }

  Future<bool> openNotificationSettings() async {
    try {
      return await _nativeChannel.invokeMethod<bool>(
            'openNotificationSettings',
          ) ??
          false;
    } on PlatformException catch (error) {
      debugPrint('[Notification] Could not open Android settings: $error');
      return false;
    }
  }

  Future<void> _ensureTimeZoneInitialized() async {
    if (_timeZoneInitialized) return;
    tzdata.initializeTimeZones();
    final timeZone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(timeZone.identifier));
    _timeZoneInitialized = true;
  }

  Future<bool> showInstant({
    required int id,
    required String title,
    required String body,
    String? payload,
    List<AndroidNotificationAction>? actions,
    bool autoCancel = false,
  }) {
    return _enqueueForId(id, () async {
      if (!_isInitialized) await initialize();

      try {
        final now = DateTime.now();
        final signature = '$title\n$body\n${payload ?? ''}';
        final lastShownAt = _lastShownAtById[id];
        if (lastShownAt != null &&
            now.difference(lastShownAt) < const Duration(seconds: 2) &&
            _lastShownSignatureById[id] == signature) {
          return true;
        }
        _lastShownAtById[id] = now;
        _lastShownSignatureById[id] = signature;

        final androidDetails = AndroidNotificationDetails(
          alertChannelId,
          'Session Alerts',
          channelDescription:
              'Notifications when your agent needs input or sends an alert',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
          channelShowBadge: false,
          autoCancel: autoCancel,
          subText: scheduledRunLabel(payload),
          styleInformation: BigTextStyleInformation(body, contentTitle: title),
          actions: actions,
        );
        final details = NotificationDetails(
          android: androidDetails,
          windows: const WindowsNotificationDetails(),
        );

        await _plugin.show(
          id: id,
          title: title,
          body: body,
          notificationDetails: details,
          payload: payload,
        );
        debugPrint('[Notification] shown: "$title" (id=$id)');
        _flashTaskbar();
        return true;
      } catch (e) {
        debugPrint('[Notification] show error: $e');
        return false;
      }
    });
  }

  static const _ringtone = UriAndroidNotificationSound(
    'content://settings/system/ringtone',
  );

  /// Rings for an agent's call until it is answered, declined or over. Android
  /// shows it like a regular phone call: a pop-up while the phone is in use,
  /// and the app's call screen while it is locked or off. False when there is
  /// no such pop-up, so the app has to show the call itself.
  ///
  /// [popup] brings the pop-up back while the call rings, after the
  /// notification drawer or another pop-up covered it. It is off once the call
  /// has the app's own screen.
  Future<bool> showAgentCall(AgentCall call, {required bool popup}) {
    // A browser tab rings on screen only.
    if (AppPlatform.isWeb) return Future<bool>.value(false);
    return _enqueueForId(call.notificationId, () async {
      if (!_isInitialized) await initialize(requestPermissions: false);
      try {
        final timeoutMs =
            call.expiresAt
                ?.difference(DateTime.now())
                .inMilliseconds
                .clamp(1000, 120000) ??
            60000;
        final body = [
          if (call.urgent) 'Urgent.',
          call.reason,
        ].where((part) => part.isNotEmpty).join(' ');
        if (AppPlatform.isAndroid &&
            await const CallNotification().show(
              id: call.notificationId,
              channelId: callChannelId,
              caller: call.agent,
              text: body,
              source: call.source,
              payload: call.encode(),
              answerActionId: callAnswerActionId,
              declineActionId: callDeclineActionId,
              timeoutMs: timeoutMs,
              keepPopup: popup,
            )) {
          return true;
        }
        await _plugin.show(
          id: call.notificationId,
          title: '${call.agent} is calling',
          body: body,
          payload: call.encode(),
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              callChannelId,
              'Agent Calls',
              channelDescription: 'Rings when an agent calls you',
              importance: Importance.max,
              priority: Priority.max,
              category: AndroidNotificationCategory.call,
              fullScreenIntent: true,
              ongoing: true,
              autoCancel: false,
              // The socket and a push can both report one call.
              onlyAlertOnce: true,
              sound: _ringtone,
              audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
              vibrationPattern: Int64List.fromList([0, 1000, 1000]),
              // FLAG_INSISTENT repeats the sound until the card goes.
              additionalFlags: Int32List.fromList([4]),
              timeoutAfter: timeoutMs,
              channelShowBadge: false,
              subText: call.source,
              styleInformation: BigTextStyleInformation(body),
              actions: agentCallActions,
            ),
            iOS: const DarwinNotificationDetails(
              interruptionLevel: InterruptionLevel.timeSensitive,
            ),
            windows: const WindowsNotificationDetails(),
          ),
        );
        _flashTaskbar();
        return false;
      } catch (e) {
        debugPrint('[Notification] call show error: $e');
        return false;
      }
    });
  }

  /// Stops the ringing of [call].
  Future<void> stopAgentCall(AgentCall call) => _enqueueForId(
    call.notificationId,
    () => AppPlatform.isAndroid
        ? const CallNotification().stop(call.notificationId)
        : _plugin.cancel(id: call.notificationId),
  );

  Future<bool> showSessionCompletion({
    required int id,
    required String title,
    required String body,
    required String payload,
    bool unread = true,
  }) {
    return _enqueueForId(id, () async {
      if (!_isInitialized) await initialize();

      try {
        final now = DateTime.now();
        final signature = '$title\n$body\n$payload\n$unread';
        final lastShownAt = _lastShownAtById[id];
        if (lastShownAt != null &&
            now.difference(lastShownAt) < const Duration(seconds: 2) &&
            _lastShownSignatureById[id] == signature) {
          return true;
        }
        _lastShownAtById[id] = now;
        _lastShownSignatureById[id] = signature;

        await _showSessionCompletionRaw(
          id: id,
          title: title,
          body: body,
          payload: payload,
          unread: unread,
          alert: true,
        );
        _flashTaskbar();
        await _refreshCompletedSessionSummary();
        return true;
      } catch (e) {
        debugPrint('[Notification] completion show error: $e');
        return false;
      }
    });
  }

  /// Marks one completion read without discarding its notification. Reposting
  /// it on the no-badge channel preserves the card until the user swipes it.
  /// [payload] is the tap target to use when neither the shade nor this
  /// process knows the card's own, such as after an app restart.
  Future<bool> markSessionCompletionRead(int id, {required String payload}) {
    // iOS has no quiet channel to repost on; the card simply stays.
    if (AppPlatform.isIOS) return Future<bool>.value(true);
    return _enqueueForId(id, () async {
      if (!_isInitialized) await initialize();

      try {
        ActiveNotification? existing;
        for (final notification in await _plugin.getActiveNotifications()) {
          if (notification.id == id) {
            existing = notification;
            break;
          }
        }
        if (existing == null || existing.channelId == completionReadChannelId) {
          return existing != null;
        }

        final shadePayload = existing.payload ?? '';
        await _plugin.cancel(id: id);
        await _showSessionCompletionRaw(
          id: id,
          title: existing.title ?? 'Session finished',
          body: existing.body ?? '',
          payload: shadePayload.isNotEmpty
              ? shadePayload
              : _completionPayloadById[id] ?? payload,
          unread: false,
          alert: false,
        );
        await _refreshCompletedSessionSummary();
        return true;
      } catch (e) {
        debugPrint('[Notification] completion read error: $e');
        return false;
      }
    });
  }

  Future<void> _showSessionCompletionRaw({
    required int id,
    required String title,
    required String body,
    required String payload,
    required bool unread,
    required bool alert,
  }) {
    _completionPayloadById[id] = payload;
    final channelId = unread
        ? completionUnreadChannelId
        : completionReadChannelId;
    final channelName = unread
        ? 'Unread Completed Sessions'
        : 'Completed Sessions';
    final details = NotificationDetails(
      windows: const WindowsNotificationDetails(),
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: unread
            ? 'Sessions that finished and have not been opened yet'
            : 'Completed session notifications already opened',
        importance: unread ? Importance.high : Importance.low,
        priority: unread ? Priority.high : Priority.low,
        playSound: alert && unread,
        enableVibration: alert && unread,
        channelShowBadge: unread,
        groupKey: completedSessionsGroup,
        groupAlertBehavior: GroupAlertBehavior.children,
        autoCancel: true,
        onlyAlertOnce: !alert,
        silent: !alert,
        subText: scheduledRunLabel(payload),
        styleInformation: BigTextStyleInformation(body, contentTitle: title),
      ),
    );
    return _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: details,
      payload: payload,
    );
  }

  Future<void> _refreshCompletedSessionSummary() {
    // Group summaries and progress cards are Android shade features. On iOS
    // every repost would be a fresh banner, so they are skipped there.
    if (AppPlatform.isWindows || AppPlatform.isIOS) return Future<void>.value();
    final refresh = _groupRefreshTail.then((_) async {
      try {
        final active = await _plugin.getActiveNotifications();
        final completedSessionCount = active
            .where(
              (notification) =>
                  notification.groupKey == completedSessionsGroup &&
                  notification.id != completedSessionsSummaryId,
            )
            .length;
        await _updateGroupSummary(
          id: completedSessionsSummaryId,
          groupKey: completedSessionsGroup,
          count: completedSessionCount,
          title: completedSessionCount == 1
              ? '1 completed session'
              : '$completedSessionCount completed sessions',
          body: 'Finished session activity',
          ongoing: false,
        );
      } catch (e) {
        debugPrint('[Notification] group summary error: $e');
      }
    });
    _groupRefreshTail = refresh;
    return refresh;
  }

  Future<bool> syncActiveSessionSummary(int count) {
    if (AppPlatform.isWindows || AppPlatform.isIOS)
      return Future<bool>.value(true);
    return _enqueueForId(activeSessionsSummaryId, () async {
      if (!_isInitialized) await initialize();
      try {
        await _updateGroupSummary(
          id: activeSessionsSummaryId,
          groupKey: activeSessionsGroup,
          count: count,
          title: count == 1 ? '1 active session' : '$count active sessions',
          body: 'Agents are working',
          ongoing: true,
        );
        return true;
      } catch (e) {
        debugPrint('[Notification] active summary error: $e');
        return false;
      }
    });
  }

  /// Removes Android running-session children that are absent from an
  /// authoritative status sync. The caller converts the returned entries into
  /// fallback completions so a server/app restart cannot silently lose them.
  /// The session and run start come from the card's tag, the one field the
  /// shade reports that this app controls; see [sessionOngoingTag].
  Future<List<RecoveredSessionNotification>>
  removeStaleActiveSessionsForServer({
    required String serverId,
    required Set<int> expectedNotificationIds,
  }) async {
    if (!_isInitialized) await initialize();
    final recovered = <RecoveredSessionNotification>[];
    try {
      final active = await _plugin.getActiveNotifications();
      for (final notification in active) {
        final notificationId = notification.id;
        if (notificationId == null) continue;
        if (notification.groupKey != activeSessionsGroup ||
            notificationId == activeSessionsSummaryId ||
            expectedNotificationIds.contains(notificationId)) {
          continue;
        }
        final target = _sessionTargetFromPayload(
          notification.tag ?? notification.payload,
        );
        if (target == null || (target.serverId ?? '') != serverId) continue;
        await _plugin.cancel(id: notificationId, tag: notification.tag);
        _ongoingTagById.remove(notificationId);
        if (target.sessionId.startsWith('scheduled-')) continue;
        recovered.add(
          RecoveredSessionNotification(
            sessionId: target.sessionId,
            serverId: target.serverId,
            title: notification.title ?? 'Session',
            startedAt: target.startedAt,
          ),
        );
      }
    } catch (e) {
      debugPrint('[Notification] active reconciliation error: $e');
    }
    return recovered;
  }

  static ({String sessionId, String? serverId, DateTime? startedAt})?
  _sessionTargetFromPayload(String? payload) {
    if (payload == null) return null;
    final target = parseNotificationNavigationPayload(payload);
    final sessionId = target?.sessionId;
    if (sessionId == null || sessionId.isEmpty) return null;
    return (
      sessionId: sessionId,
      serverId: target?.serverId,
      startedAt: DateTime.tryParse(
        Uri.tryParse(payload)?.queryParameters['startedAt'] ?? '',
      ),
    );
  }

  Future<void> _updateGroupSummary({
    required int id,
    required String groupKey,
    required int count,
    required String title,
    required String body,
    required bool ongoing,
  }) async {
    if (count == 0) {
      await _plugin.cancel(id: id);
      return;
    }
    final isCompletedGroup = groupKey == completedSessionsGroup;
    final channelId = isCompletedGroup
        ? completionReadChannelId
        : activeWorkChannelId;
    final channelName = isCompletedGroup ? 'Completed Sessions' : 'Active Work';
    final channelDescription = isCompletedGroup
        ? 'Completed session notifications already opened'
        : 'Ongoing session and download progress';
    final details = NotificationDetails(
      windows: const WindowsNotificationDetails(),
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: channelDescription,
        importance: Importance.low,
        priority: Priority.low,
        playSound: false,
        enableVibration: false,
        channelShowBadge: false,
        groupKey: groupKey,
        setAsGroupSummary: true,
        groupAlertBehavior: GroupAlertBehavior.children,
        ongoing: ongoing,
        autoCancel: false,
        onlyAlertOnce: true,
        silent: true,
        number: count,
      ),
    );
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: details,
      payload: 'sessions',
    );
  }

  Future<bool> showOngoingProgress({
    required int id,
    required String title,
    required String body,
    String? payload,
    double? progress,
    bool indeterminate = false,
    DateTime? startedAt,
    List<AndroidNotificationAction>? actions,
    String? groupKey,
  }) {
    if (AppPlatform.isWindows || AppPlatform.isIOS)
      return Future<bool>.value(true);
    return _enqueueForId(id, () async {
      if (!_isInitialized) await initialize();

      try {
        final percent = progressPercent(progress);
        final tag = groupKey == activeSessionsGroup
            ? sessionOngoingTag(payload, startedAt: startedAt)
            : null;
        if (tag != null && _ongoingTagById[id] != tag) {
          await _cancelOtherCardsWithId(id, keepTag: tag);
          _ongoingTagById[id] = tag;
        }
        final androidDetails = AndroidNotificationDetails(
          activeWorkChannelId,
          'Active Work',
          channelDescription: 'Ongoing session and download progress',
          importance: Importance.low,
          priority: Priority.low,
          playSound: false,
          enableVibration: false,
          channelShowBadge: false,
          groupKey: groupKey,
          tag: tag,
          groupAlertBehavior: GroupAlertBehavior.children,
          ongoing: true,
          autoCancel: false,
          onlyAlertOnce: true,
          showProgress: indeterminate || progress != null,
          maxProgress: 100,
          progress: percent,
          indeterminate: indeterminate,
          showWhen: startedAt != null,
          when: startedAt?.millisecondsSinceEpoch,
          usesChronometer: startedAt != null,
          subText: scheduledRunLabel(payload),
          styleInformation: BigTextStyleInformation(body, contentTitle: title),
          actions: actions,
        );
        final details = NotificationDetails(
          android: androidDetails,
          windows: const WindowsNotificationDetails(),
        );
        await _plugin.show(
          id: id,
          title: title,
          body: body,
          notificationDetails: details,
          payload: payload,
        );
        return true;
      } catch (e) {
        debugPrint('[Notification] ongoing/progress show error: $e');
        return false;
      }
    });
  }

  Future<bool> cancel(int id) {
    return _enqueueForId(id, () async {
      if (!_isInitialized) await initialize();

      try {
        await _plugin.cancel(id: id);
        await _cancelOtherCardsWithId(id);
        _completionPayloadById.remove(id);
        _ongoingTagById.remove(id);
        return true;
      } catch (e) {
        debugPrint('[Notification] cancel error: $e');
        return false;
      }
    });
  }

  /// Removes every shade card with [id] except the one tagged [keepTag].
  /// Android keys cards by (tag, id), so a plain cancel leaves tagged cards
  /// in place, and a card from an earlier run or an older app version would
  /// otherwise sit beside the new one.
  Future<void> _cancelOtherCardsWithId(int id, {String? keepTag}) async {
    if (AppPlatform.isWindows) return;
    for (final notification in await _plugin.getActiveNotifications()) {
      if (notification.id != id || notification.tag == keepTag) continue;
      await _plugin.cancel(id: id, tag: notification.tag);
    }
  }

  Future<bool> dismissSessionCompletion(int id) {
    return _enqueueForId(id, () async {
      if (!_isInitialized) await initialize();
      try {
        await _plugin.cancel(id: id);
        _completionPayloadById.remove(id);
        await _refreshCompletedSessionSummary();
        return true;
      } catch (e) {
        debugPrint('[Notification] completion dismiss error: $e');
        return false;
      }
    });
  }

  Future<bool> scheduleReminder({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledTime,
    String? payload,
  }) async {
    if (!_isInitialized) await initialize();
    await _ensureTimeZoneInitialized();

    try {
      const androidDetails = AndroidNotificationDetails(
        reminderChannelId,
        'Reminders',
        channelDescription: 'Scheduled reminders from your agent',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
        channelShowBadge: false,
      );
      const details = NotificationDetails(
        android: androidDetails,
        windows: WindowsNotificationDetails(),
      );

      final scheduledTz = tz.TZDateTime.from(scheduledTime, tz.local);

      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body.isEmpty ? null : body,
        scheduledDate: scheduledTz,
        notificationDetails: details,
        androidScheduleMode: AppBuild.supportsExactAlarms
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
        payload: payload ?? 'sessions',
      );

      debugPrint(
        '[Notification] scheduled: "$title" at $scheduledTime (id=$id)',
      );
      return true;
    } catch (e) {
      debugPrint('[Notification] schedule error: $e');
      return false;
    }
  }
}

class RecoveredSessionNotification {
  const RecoveredSessionNotification({
    required this.sessionId,
    required this.serverId,
    required this.title,
    this.startedAt,
  });

  final String sessionId;
  final String? serverId;
  final String title;
  final DateTime? startedAt;
}
