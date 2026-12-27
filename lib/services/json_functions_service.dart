import 'dart:convert';
import 'dart:io';
import 'package:discord_storage/services/logger_service.dart';

class JsonFunctions {
  String writeJson(int partNo, String channelId, String messageId) {
    Map<String, dynamic> jsonObj = {
      'partNo': partNo,
      'channelId': channelId,
      'messageId': messageId
    };

    String jsonString = jsonEncode(jsonObj);
    Logger.info('JSON written: $jsonString');
    return jsonString;
  }

  String getSecondLine(String filePath) {
    try {
      Logger.info('Reading second line from file: $filePath');
      List<String> lines = File(filePath).readAsLinesSync();
      if (lines.length >= 2) {
        Logger.info('Second line found: ${lines[1]}');
        return lines[1];
      } else {
        Logger.info('Second line not found in the file.');
      }
    } catch (e) {
      Logger.error('File read error: $e');
    }
    return '';
  }
}




