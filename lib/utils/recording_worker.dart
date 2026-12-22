import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:netmanager/types/recording/record.dart';
import 'package:netmanager/types/recording/recorded_data.dart';
import 'package:netmanager/utils/recording_export.dart';

RecordedData parseRecordedDataJson(String content) {
  final decoded = jsonDecode(content);

  if (decoded is! Map) {
    throw const FormatException("Recording file must contain a JSON object.");
  }

  return RecordedData.fromJson(Map<String, dynamic>.from(decoded));
}

Future<RecordedData> parseRecordedDataInBackground(String content) {
  return compute<String, RecordedData>(parseRecordedDataJson, content);
}

List<Record> _parseLiveRecordingRecords(String content) {
  final decoded = jsonDecode(content);

  if (decoded is! Map) {
    throw const FormatException("Live recording must contain a JSON object.");
  }

  final records = decoded['records'];
  if (records is! List) return <Record>[];

  return records
      .whereType<Map>()
      .map((item) => Record.fromJson(Map<String, dynamic>.from(item)))
      .toList(growable: false);
}

Future<List<Record>> parseLiveRecordingRecordsInBackground(String content) {
  return compute<String, List<Record>>(_parseLiveRecordingRecords, content);
}

String _convertRecordingJson(List<String> message) {
  if (message.length != 2) {
    throw ArgumentError("Expected recording JSON and export format.");
  }

  final data = parseRecordedDataJson(message[0]);
  switch (message[1]) {
    case "csv":
      return recordedDataToCsv(data);
    case "kml":
      return recordedDataToKml(data);
    default:
      throw ArgumentError("Unsupported recording export format.");
  }
}

Future<String> convertRecordingJsonInBackground(String content, String format) {
  return compute<List<String>, String>(_convertRecordingJson, <String>[
    content,
    format,
  ]);
}
