import 'package:discord_storage/screens/settings/service.dart';

String formatBytes(num bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double value = bytes.toDouble();
  int unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  String text = value.toStringAsFixed(unit == 0 || value >= 100 ? 0 : 1);
  if (SettingsService.languageCode == 'tr') text = text.replaceAll('.', ',');
  return '$text ${units[unit]}';
}

String formatDate(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  final time = '${two(date.hour)}:${two(date.minute)}';
  return SettingsService.languageCode == 'tr'
      ? '${two(date.day)}.${two(date.month)}.${date.year} $time'
      : '${date.year}-${two(date.month)}-${two(date.day)} $time';
}

/// Discord kimliklerinin içinde oluşturulma zamanı vardır; kanal ve mesaj
/// kimliğinden dosyanın ne zaman yüklendiği bulunur.
DateTime? dateOfDiscordId(String? id) {
  final value = int.tryParse(id ?? '');
  if (value == null || value < 1 << 22) return null;
  return DateTime.fromMillisecondsSinceEpoch((value >> 22) + 1420070400000);
}
