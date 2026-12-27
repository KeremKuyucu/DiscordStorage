import 'dart:io';
import 'package:local_notifier/local_notifier.dart';
import 'package:discord_storage/services/android_platform.dart';
import 'package:discord_storage/services/logger_service.dart';

enum NotificationPriority { low, normal, high, urgent }
enum NotificationType { info, success, warning, error, progress }

class NotificationService {
  static final NotificationService instance = NotificationService._privateConstructor();

  NotificationService._privateConstructor();

  static Future<void> init() async {
    await instance.initializeNotifications();
  }

  Future<void> initializeNotifications() async {
    if (Platform.isAndroid) return;
    try {
      Logger.info('Initializing local_notifier on Windows...');
      await localNotifier.setup(
        appName: 'DiscordStorage',
        shortcutPolicy: ShortcutPolicy.requireCreate,
      );
      Logger.info('local_notifier initialized successfully.');
    } catch (e) {
      Logger.error('Error initializing notifications: $e');
    }
  }

  /// Temel bildirim gösterme
  Future<void> showNotification(
    String title,
    String body, {
    int? id,
    NotificationPriority priority = NotificationPriority.normal,
    NotificationType type = NotificationType.info,
    bool playSound = false,
    String? payload,
    Duration? timeout,
  }) async {
    try {
      Logger.info('Showing notification: $title - $body (playSound: $playSound)');

      if (Platform.isAndroid) {
        await AndroidPlatform.notify(title, body);
        return;
      }

      final notification = LocalNotification(
        title: title,
        body: body,
        silent: !playSound, // playSound false ise bildirim tamamen sessizdir
      );

      await notification.show();
    } catch (e) {
      Logger.error('Error showing notification: $e');
    }
  }

  /// Başarı bildirimi
  Future<void> showSuccessNotification(
    String title,
    String message, {
    bool playSound = true,
    String? payload,
    Duration? timeout,
  }) async {
    await showNotification(
      title,
      message,
      type: NotificationType.success,
      priority: NotificationPriority.high,
      playSound: playSound,
      payload: payload,
      timeout: timeout,
    );
  }

  /// Hata bildirimi
  Future<void> showErrorNotification(
    String title,
    String error, {
    String? details,
    bool expandable = true,
    String? payload,
  }) async {
    String body = error;
    if (details != null && details.isNotEmpty) {
      body += '\n\nDetaylar: $details';
    }

    await showNotification(
      title,
      body,
      type: NotificationType.error,
      priority: NotificationPriority.urgent,
      playSound: true,
      payload: payload,
    );
  }

  /// Uyarı bildirimi
  Future<void> showWarningNotification(
    String title,
    String message, {
    String? payload,
  }) async {
    await showNotification(
      title,
      message,
      type: NotificationType.warning,
      priority: NotificationPriority.high,
      playSound: false,
      payload: payload,
    );
  }
}
