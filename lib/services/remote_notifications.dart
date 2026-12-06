import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../models/remote_models.dart';

typedef RemoteActionCallback = Future<void> Function(String actionId);

@pragma('vm:entry-point')
void onBackgroundNotificationAction(NotificationResponse response) {
  RemoteNotifications.instance.handleAction(response.actionId);
}

class RemoteNotifications {
  RemoteNotifications._();
  static final RemoteNotifications instance = RemoteNotifications._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  RemoteActionCallback? onAction;
  bool _ready = false;

  void handleAction(String? actionId) {
    if (actionId == null || actionId.isEmpty) return;
    onAction?.call(actionId);
  }

  Future<void> init() async {
    if (_ready) return;
    _ready = true;

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    final iosCategories = [
      DarwinNotificationCategory(
        'tv_controls',
        actions: <DarwinNotificationAction>[
          DarwinNotificationAction.plain('play_pause', 'Play / Pause'),
          DarwinNotificationAction.plain('mute', 'Mute'),
          DarwinNotificationAction.plain('vol_down', 'Vol -'),
          DarwinNotificationAction.plain('vol_up', 'Vol +'),
        ],
      ),
    ];
    final iosInit = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
      notificationCategories: iosCategories,
    );
    await _plugin.initialize(
      InitializationSettings(android: androidInit, iOS: iosInit),
      onDidReceiveNotificationResponse: (r) => handleAction(r.actionId),
      onDidReceiveBackgroundNotificationResponse: onBackgroundNotificationAction,
    );

    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
  }

  Future<void> showRemoteControlNotification(TvLiveSnapshot snap) async {
    final title = snap.name.isNotEmpty ? snap.name : 'TV Remote';
    final body = snap.nowTitle.isNotEmpty
        ? '${snap.nowPlaying ? "▶" : "❚❚"} ${snap.nowTitle}${snap.nowArtist.isNotEmpty ? " · ${snap.nowArtist}" : ""}'
        : (snap.online ? 'TV is online · Quick controls ready' : 'TV is offline');

    await _plugin.show(
      101,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'noemt_tv_remote_controls',
          'TV Remote Quick Controls',
          channelDescription: 'Interactive TV remote buttons and playback state',
          importance: Importance.low,
          priority: Priority.low,
          ongoing: true,
          actions: <AndroidNotificationAction>[
            AndroidNotificationAction('play_pause', 'Play/Pause', showsUserInterface: false),
            AndroidNotificationAction('mute', 'Mute', showsUserInterface: false),
            AndroidNotificationAction('vol_down', 'Vol -', showsUserInterface: false),
            AndroidNotificationAction('vol_up', 'Vol +', showsUserInterface: false),
          ],
        ),
        iOS: DarwinNotificationDetails(categoryIdentifier: 'tv_controls'),
      ),
    );
  }

  Future<void> notifyStatus(String title, String body) async {
    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch & 0x7FFFFFFF,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'noemt_tv_remote_events',
          'TV Status Alerts',
          channelDescription: 'TV online state and cast confirmations',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
        iOS: DarwinNotificationDetails(),
      ),
    );
  }
}
