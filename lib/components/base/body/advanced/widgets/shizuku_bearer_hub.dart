import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ShizukuBearerHub {
  ShizukuBearerHub._();
  static final ShizukuBearerHub instance = ShizukuBearerHub._();

  static const EventChannel _events = EventChannel(
    "pw.dotto.netmanager/bearers/events",
  );

  final ValueNotifier<int> revision = ValueNotifier(0);
  final ValueNotifier<String?> lastError = ValueNotifier(null);
  final Map<int, Map<int, Map<String, dynamic>>> _bySlot = {};
  StreamSubscription<dynamic>? _subscription;

  bool get listening => _subscription != null;

  Future<void> startListening() async {
    if (_subscription != null) return;

    _subscription = _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object error, StackTrace _) {
        lastError.value = error.toString();
        revision.value++;
      },
    );
  }

  Future<void> stopListening({bool clearData = true}) async {
    await _subscription?.cancel();
    _subscription = null;
    if (clearData) clear();
  }

  void clear() {
    if (_bySlot.isEmpty && lastError.value == null) return;

    _bySlot.clear();
    lastError.value = null;
    revision.value++;
  }

  List<Map<String, dynamic>> bearersFor(int slot) {
    final records = _bySlot[slot];
    if (records == null) return const [];
    final ids = records.keys.toList()..sort();

    return [for (final id in ids) Map<String, dynamic>.from(records[id]!)];
  }

  void _onEvent(Object? raw) {
    try {
      final Map<String, dynamic> event;
      if (raw is String) {
        event = (jsonDecode(raw) as Map).cast<String, dynamic>();
      } else if (raw is Map) {
        event = raw.cast<String, dynamic>();
      } else {
        return;
      }

      if (event["event"] == "error") {
        lastError.value = event["message"]?.toString();
        revision.value++;
        return;
      }

      final slot = event["slot"];
      final id = event["data_connection_id"];
      if (slot is! num || id is! num) return;

      final slotId = slot.toInt();
      final connectionId = id.toInt();
      final records = _bySlot.putIfAbsent(slotId, () => {});

      if (event["active"] == false) {
        records.remove(connectionId);
        if (records.isEmpty) _bySlot.remove(slotId);
      } else {
        records[connectionId] = Map<String, dynamic>.from(event);
        lastError.value = null;
      }

      revision.value++;
    } catch (error) {
      lastError.value = "Could not parse Shizuku bearer event: $error.";
      revision.value++;
    }
  }
}
