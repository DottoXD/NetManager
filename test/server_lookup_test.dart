import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:netmanager/components/base/body/speedtest/server_lookup.dart';

void main() {
  const base = 'https://example.org';
  test('validate configured URL', () {
    expect(validServerUrl(''), isFalse);
    expect(validServerUrl('https://'), isFalse);
    expect(validServerUrl(base), isTrue);
  });
  test('fallback, fastest valid ping and no transfer', () async {
    final servers = [
      for (final id in ['slow', 'offline', 'fast'])
        {
          'name': id,
          'server': '//$id.example.org/backend',
          'pingURL': 'empty.php',
          'dlURL': 'dl',
          'ulURL': 'ul',
        },
    ];
    final client = MockClient(
      (r) async => http.Response(
        r.url.path.endsWith('.json') ? 'not JSON' : jsonEncode(servers),
        200,
      ),
    );
    final result = await findServers(
      client,
      base,
      () => true,
      probe: (_, url) async {
        expect(url.path, '/backend/empty.php');
        return {'slow': 140, 'fast': 20}[url.host.split('.').first];
      },
    );
    expect(result.map((s) => s['name']), ['fast', 'slow']);
  });
  test('empty lists and failed requests terminate', () async {
    var count = 0;
    final result = await findServers(
      MockClient((r) async => http.Response('[]', ++count == 1 ? 200 : 500)),
      base,
      () => true,
    );
    expect(result, isEmpty);
    expect(count, 2);
  });
  test('discard stale request', () async {
    var valid = true;
    final client = MockClient((r) async {
      valid = false;
      return http.Response('[]', 200);
    });
    expect(await findServers(client, base, () => valid), isEmpty);
  });
}
