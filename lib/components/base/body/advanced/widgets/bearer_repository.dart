class BearerRepository {
  static const List<String> _supplementalFields = [
    "network_type",
    "network_label",
    "apn_types",
    "apn_type_bitmask",
    "apn_protocol",
    "apn_roaming_protocol",
    "qos_class",
    "qci",
    "5qi",
    "qfi",
    "qos_averaging_window_ms",
    "qos_max_dl_kbps",
    "qos_max_ul_kbps",
    "qos_guaranteed_dl_kbps",
    "qos_guaranteed_ul_kbps",
    "data_connection_id",
    "state",
    "state_label",
    "transport_type",
    "transport_label",
    "last_cause_code",
  ];

  static List<Map<String, dynamic>> combine({
    required List<Map<String, dynamic>> netManagerDiag,
    required List<Map<String, dynamic>> telephony,
  }) {
    final result = netManagerDiag
        .map(
          (record) => <String, dynamic>{
            ...record,
            "source": "netmanagerdiag",
            "identifier_type": "eps_bearer_id",
            if (record["qci"] != null) "qos_class": "QCI",
          },
        )
        .toList();

    for (final androidRecord in telephony) {
      if (androidRecord["active"] == false) continue;

      final matchIndex = _findUniqueCompatibleDefaultBearer(
        result,
        androidRecord,
      );

      if (matchIndex >= 0) {
        final merged = result[matchIndex];

        for (final field in _supplementalFields) {
          final current = merged[field];
          final incoming = androidRecord[field];

          if ((current == null || current == "") &&
              incoming != null &&
              incoming != "") {
            merged[field] = incoming;
          }
        }
        merged["supplemental_source"] = "telephony";
        continue;
      }

      if (_hasDefaultBearerForApn(result, androidRecord)) continue;

      result.add({
        ...androidRecord,
        "source": "telephony",
        "identifier_type": "data_connection_id",
        "dedicated": false,
      });
    }

    return result;
  }

  static int _findUniqueCompatibleDefaultBearer(
    List<Map<String, dynamic>> diagRecords,
    Map<String, dynamic> androidRecord,
  ) {
    final apn = _normaliseApn(androidRecord["apn"]);
    if (apn == null) return -1;

    final candidates = <int>[];
    for (var index = 0; index < diagRecords.length; index++) {
      final diag = diagRecords[index];

      if (diag["dedicated"] == true) continue;
      if (_normaliseApn(diag["apn"]) != apn) continue;
      if (_qosConflicts(diag, androidRecord)) continue;

      candidates.add(index);
    }

    return candidates.length == 1 ? candidates.single : -1;
  }

  static bool _hasDefaultBearerForApn(
    List<Map<String, dynamic>> diagRecords,
    Map<String, dynamic> androidRecord,
  ) {
    final apn = _normaliseApn(androidRecord["apn"]);
    if (apn == null) return false;

    return diagRecords.any(
      (diag) => diag["dedicated"] != true && _normaliseApn(diag["apn"]) == apn,
    );
  }

  static bool _qosConflicts(
    Map<String, dynamic> left,
    Map<String, dynamic> right,
  ) {
    final leftClass = _qosClass(left);
    final rightClass = _qosClass(right);

    if (leftClass != null && rightClass != null && leftClass != rightClass) {
      return true;
    }

    final leftValue = _qosValue(left);
    final rightValue = _qosValue(right);

    return leftValue != null && rightValue != null && leftValue != rightValue;
  }

  static String? _normaliseApn(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim().toLowerCase();
  }

  static String? _qosClass(Map<String, dynamic> record) {
    final value = record["qos_class"];

    if (value is String && value.isNotEmpty) return value.toUpperCase();
    if (record["5qi"] != null) return "5QI";
    if (record["qci"] != null) return "QCI";

    return null;
  }

  static int? _qosValue(Map<String, dynamic> record) {
    final value = record["5qi"] ?? record["qci"];
    return value is num ? value.toInt() : null;
  }
}
