import 'dart:convert';

import 'package:http/http.dart' as http;

bool validServerUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;
}

Future<int?> probeServer(http.Client client, Uri endpoint) async {
  final timer = Stopwatch()..start();
  try {
    final result = await client
        .head(endpoint)
        .timeout(const Duration(seconds: 3));
    if (result.statusCode >= 200 && result.statusCode < 300) {
      return timer.elapsedMilliseconds;
    }
  } catch (_) {
    // Skip unreachable servers without cancelling other probes.
  }
  return null;
}

Future<List<Map<String, dynamic>>> findServers(
  http.Client client,
  String base,
  bool Function() current, {
  Future<int?> Function(http.Client, Uri) probe = probeServer,
}) async {
  for (final path in ['server-list.json', 'backend-servers/servers.php']) {
    if (!current()) return [];
    try {
      final response = await client
          .get(Uri.parse('$base/$path'))
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) continue;
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! List || data.isEmpty) continue;
      final ranked = <({int time, Map<String, dynamic> server})>[];
      for (var i = 0; i < data.length && current(); i += 5) {
        await Future.wait(
          data.skip(i).take(5).map((item) async {
            if (item is! Map<String, dynamic> ||
                !['name', 'server', 'dlURL', 'ulURL', 'pingURL'].every(
                  (key) =>
                      item[key] is String &&
                      (item[key] as String).trim().isNotEmpty,
                )) {
              return;
            }
            var root = item['server'] as String;
            if (root.startsWith('//')) root = 'https:$root';
            if (!root.endsWith('/')) root += '/';
            final path = item['pingURL'] as String;
            final target = path.startsWith('//')
                ? 'https:$path'
                : path.startsWith('/')
                ? '$root${path.substring(1)}'
                : Uri.tryParse(root)?.resolve(path).toString();
            if (target == null || !validServerUrl(target)) return;
            final ms = await probe(client, Uri.parse(target));
            if (ms != null) ranked.add((time: ms, server: item));
          }),
        );
      }
      if (!current()) return [];
      if (ranked.isNotEmpty) {
        ranked.sort((a, b) => a.time.compareTo(b.time));
        return ranked.map((e) => e.server).toList();
      }
    } catch (_) {
      // Some installations only expose the PHP endpoint.
    }
  }
  return [];
}
