import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:discord_storage/screens/settings/service.dart';
import 'package:http/http.dart' as http;
import 'package:discord_storage/services/logger_service.dart';
import 'package:discord_storage/services/storage_channels.dart';

class DiscordService {
  DiscordService();

  Map<String, String> get _headers => {
    'Authorization': 'Bot ${SettingsService.token}',
    'Content-Type': 'application/json',
  };

  /// Her dosyanın ayrı kanalda durduğu eski yapıdan kalan dosya kanalları.
  Future<List<Map<String, String>>> getChannelsInCategory() async {
    final url = Uri.parse(
      'https://discord.com/api/v10/guilds/${SettingsService.guildId}/channels',
    );

    try {
      final response = await http.get(url, headers: _headers);

      if (response.statusCode == 200) {
        final List<dynamic> channels = jsonDecode(response.body);

        final filteredChannels = channels.where(
          (channel) =>
              channel['parent_id'] == SettingsService.categoryId &&
              channel['type'] != 4 &&
              channel['name'] != StorageChannels.backupName &&
              channel['name'] != StorageChannels.uploadName,
        );

        Logger.info('Fetched ${filteredChannels.length} channels in category.');
        return filteredChannels.map<Map<String, String>>((channel) {
          return {'id': channel['id'], 'name': channel['name']};
        }).toList();
      } else {
        Logger.error('API error: ${response.statusCode} - ${response.body}');
        throw Exception('API error: ${response.statusCode}');
      }
    } catch (e) {
      Logger.error('getChannelsInCategory error: $e');
      rethrow;
    }
  }

  Future<String> getFileUrl(
    String channelId,
    String messageId, {
    int maxRetries = 3,
    Duration initialDelay = const Duration(seconds: 1),
  }) async {
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        Logger.info(
          'Attempt $attempt/$maxRetries: Getting file URL for message $messageId',
        );

        final response = await http
            .get(
              Uri.parse(
                'https://discord.com/api/v10/channels/$channelId/messages/$messageId',
              ),
              headers: _headers,
            )
            .timeout(const Duration(seconds: 15));

        // ✅ Başarılı durum
        if (response.statusCode == 200) {
          final jsonResponse = jsonDecode(response.body);
          if (jsonResponse['attachments'] != null &&
              jsonResponse['attachments'].isNotEmpty) {
            final url = jsonResponse['attachments'][0]['url'];
            Logger.info('Success! File URL retrieved: $url');
            return url;
          } else {
            Logger.error('Logical Error: No attachment found in the message.');
            return '';
          }
        }

        // ❌ Rate Limit (429)
        if (response.statusCode == 429) {
          final data = jsonDecode(response.body);
          final retryAfter = (data['retry_after'] as num?)?.toDouble() ?? 1.0;
          Logger.error(
            'Rate limited! Must wait $retryAfter seconds before retrying...',
          );
          await Future.delayed(
            Duration(milliseconds: (retryAfter * 1000).toInt()),
          );

          attempt--; // denemeyi sayma, tekrar et
          continue;
        }

        // ❌ Tekrar denemeye değmeyen hatalar
        if (response.statusCode == 404 ||
            response.statusCode == 403 ||
            response.statusCode == 401) {
          Logger.error('Client Error: ${response.statusCode}. Not retrying.');
          return '';
        }

        // ❌ Diğer hatalar (5xx vs.)
        Logger.error(
          'Server/Unexpected status ${response.statusCode} on attempt $attempt',
        );
      } on TimeoutException {
        Logger.error('Request timed out on attempt $attempt.');
      } on SocketException {
        Logger.error('Network error (SocketException) on attempt $attempt.');
      } catch (e) {
        Logger.error('Unexpected exception on attempt $attempt: $e');
      }

      // Eğer başarısız olduysak ve hâlâ deneme hakkı varsa -> exponential backoff
      if (attempt < maxRetries) {
        final delay = initialDelay * pow(2, attempt - 1);
        Logger.info('Waiting ${delay.inSeconds}s before retrying...');
        await Future.delayed(delay);
      }
    }

    Logger.error('All $maxRetries attempts failed for message $messageId.');
    return '';
  }
}
