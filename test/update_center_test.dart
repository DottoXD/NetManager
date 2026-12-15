import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netmanager/components/dialogs/update_center.dart';
import 'package:netmanager/l10n/app_localizations.dart';

void main() {
  for (final mode in ['current', 'available', 'unverified', 'offline']) {
    testWidgets('Release center $mode', (tester) async {
      const channel = MethodChannel('updates-test');
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        if (mode == 'offline') throw PlatformException(code: 'NETWORK');
        if (call.method == 'installRelease') return null;
        return {
          'newer': mode != 'current',
          'tag': '0.2.5',
          'installed': '0.2.4-foss',
          'notes': 'Fixes',
          if (mode != 'unverified') 'digest': 'abc',
        };
      });
      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: UpdateCenter(channel: channel)),
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, ['latestRelease']);
      final button = find.text('Descargar y verificar APK');
      if (mode == 'available') {
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(calls.last, 'installRelease');
      } else {
        expect(button, findsNothing);
      }
    });
  }
}
