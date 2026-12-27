import 'dart:async';
import 'package:flutter/services.dart';

/// Android'e özgü işlevler. Karşılıkları MainActivity.kt dosyasındadır; diğer
/// platformlarda çağrılmamalıdır.
class AndroidPlatform {
  static const MethodChannel _channel = MethodChannel('discordstorage/android');

  /// Uygulama açıkken tıklanan `discordstorage://` linkleri.
  static final Stream<String> links = () {
    final controller = StreamController<String>.broadcast();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'link') controller.add(call.arguments as String);
    });
    return controller.stream;
  }();

  /// Uygulamayı açan link; yoksa null.
  static Future<String?> openedLink() => _channel.invokeMethod('openedLink');

  static Future<void> notify(String title, String body) =>
      _channel.invokeMethod('notify', {'title': title, 'body': body});

  /// Metni cihazın güvenli anahtar deposundaki anahtarla şifreler.
  static Future<String> encrypt(String text) async =>
      (await _channel.invokeMethod<String>('encrypt', {'text': text}))!;

  static Future<String> decrypt(String text) async =>
      (await _channel.invokeMethod<String>('decrypt', {'text': text}))!;

  /// Dosyayı İndirilenler klasörüne taşır ve yeni adresini (`content://`) döndürür.
  static Future<String> moveToDownloads(String path, String name) async =>
      (await _channel.invokeMethod<String>('moveToDownloads', {'path': path, 'name': name}))!;

  /// Dosyayı uygun bir uygulamada açar. Açabilecek uygulama yoksa false döner.
  static Future<bool> open(String uri) async =>
      await _channel.invokeMethod<bool>('open', {'uri': uri}) ?? false;
}
