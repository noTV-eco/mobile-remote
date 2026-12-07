import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/remote_api.dart';
import '../auth/sso_client.dart';
import '../i18n/strings.dart';
import '../models/remote_models.dart';

/// Notification button id -> remote input (action, value) for `/api/tv-launcher/remote/input`.
const Map<String, (String, String)> kNotificationActions = {
  'play_pause': ('media', 'toggle'),
  'mute': ('key', 'mute'),
  'vol_down': ('key', 'volume_down'),
  'vol_up': ('key', 'volume_up'),
};

/// Small persisted settings, also read by the background notification isolate.
class RemotePrefs {
  static const deviceKey = 'remote.device';
  static const languageKey = 'remote.language';
  static const pinnedKey = 'remote.notification_pinned';
  static const padModeKey = 'remote.pad_mode';

  static Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  static Future<String?> getString(String key) async => (await _prefs())?.getString(key);
  static Future<bool> getBool(String key) async => (await _prefs())?.getBool(key) ?? false;

  static Future<void> setString(String key, String? value) async {
    final p = await _prefs();
    if (p == null) return;
    value == null ? await p.remove(key) : await p.setString(key, value);
  }

  static Future<void> setBool(String key, bool value) async => (await _prefs())?.setBool(key, value);
}

/// Sends a notification button press to the TV. Runs in the app isolate or, when the app is in the
/// background or killed, in the plugin's background isolate (so it must not rely on app state).
Future<void> sendNotificationAction(String? actionId, {RemoteApi? api, String? deviceId}) async {
  final mapped = kNotificationActions[actionId];
  if (mapped == null) return;
  final device = deviceId ?? await RemotePrefs.getString(RemotePrefs.deviceKey);
  if (device == null || device.isEmpty) return;
  var client = api;
  if (client == null) {
    final sso = SsoClient();
    await sso.loadCookie();
    if (!sso.hasCookie) return;
    client = RemoteApi(sso: sso);
  }
  try {
    await client.sendInput(device, mapped.$1, mapped.$2);
  } catch (_) {
    // Nothing to show from a notification button; the TV state tells the truth.
  }
}

@pragma('vm:entry-point')
Future<void> onBackgroundNotificationAction(NotificationResponse response) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await sendNotificationAction(response.actionId);
}

class RemoteNotifications {
  RemoteNotifications._();
  static final RemoteNotifications instance = RemoteNotifications._();

  static const _controlsId = 101;

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  /// Set by the remote screen while it is open, so a foreground tap uses the live session.
  Future<void> Function(String actionId)? onAction;
  bool _ready = false;

  Future<void> _handle(String? actionId) async {
    if (actionId == null || actionId.isEmpty) return;
    final cb = onAction;
    if (cb != null) {
      await cb(actionId);
    } else {
      await sendNotificationAction(actionId);
    }
  }

  Future<void> init() async {
    if (_ready) return;
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      final iosInit = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
        notificationCategories: [
          DarwinNotificationCategory(
            'tv_controls',
            actions: <DarwinNotificationAction>[
              DarwinNotificationAction.plain('play_pause', L.t('play_pause')),
              DarwinNotificationAction.plain('mute', L.t('mute')),
              DarwinNotificationAction.plain('vol_down', L.t('volume_down')),
              DarwinNotificationAction.plain('vol_up', L.t('volume_up')),
            ],
          ),
        ],
      );
      await _plugin.initialize(
        InitializationSettings(android: androidInit, iOS: iosInit),
        onDidReceiveNotificationResponse: (r) => _handle(r.actionId),
        onDidReceiveBackgroundNotificationResponse: onBackgroundNotificationAction,
      );
      _ready = true;
    } catch (_) {
      // No plugin (tests, unsupported platform): notifications stay off.
    }
  }

  /// Asks for permission (Android 13+, iOS). Returns false when the user said no.
  Future<bool> requestPermission() async {
    await init();
    if (!_ready) return false;
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (android != null) return await android.requestNotificationsPermission() ?? true;
      final ios = _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
      if (ios != null) return await ios.requestPermissions(alert: true, sound: false, badge: false) ?? false;
    } catch (_) {
      return false;
    }
    return true;
  }

  static String controlsBody(TvLiveSnapshot snap) {
    if (snap.nowTitle.isNotEmpty) {
      return '${snap.nowPlaying ? "▶" : "❚❚"} ${snap.nowTitle}${snap.nowArtist.isNotEmpty ? " · ${snap.nowArtist}" : ""}';
    }
    return snap.online ? L.t('notif_online') : L.t('notif_offline');
  }

  Future<void> showRemoteControlNotification(TvLiveSnapshot snap) async {
    await init();
    if (!_ready) return;
    final title = snap.name.isNotEmpty ? snap.name : L.t('app_title');
    try {
      await _plugin.show(
        _controlsId,
        title,
        controlsBody(snap),
        NotificationDetails(
          android: AndroidNotificationDetails(
            'noemt_tv_remote_controls',
            L.t('notif_channel'),
            channelDescription: L.t('notif_channel_desc'),
            importance: Importance.low,
            priority: Priority.low,
            ongoing: true,
            onlyAlertOnce: true,
            showWhen: false,
            silent: true,
            actions: <AndroidNotificationAction>[
              AndroidNotificationAction(
                'play_pause',
                L.t('play_pause'),
                showsUserInterface: false,
                cancelNotification: false,
              ),
              AndroidNotificationAction('mute', L.t('mute'), showsUserInterface: false, cancelNotification: false),
              AndroidNotificationAction(
                'vol_down',
                L.t('volume_down'),
                showsUserInterface: false,
                cancelNotification: false,
              ),
              AndroidNotificationAction(
                'vol_up',
                L.t('volume_up'),
                showsUserInterface: false,
                cancelNotification: false,
              ),
            ],
          ),
          iOS: const DarwinNotificationDetails(categoryIdentifier: 'tv_controls', presentSound: false),
        ),
      );
    } catch (_) {}
  }

  Future<void> cancelRemoteControlNotification() async {
    if (!_ready) return;
    try {
      await _plugin.cancel(_controlsId);
    } catch (_) {}
  }
}
