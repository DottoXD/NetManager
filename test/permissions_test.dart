import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:netmanager/base/perms.dart';
import 'package:netmanager/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Resume only checks grants and requests require a tap', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const bridge = MethodChannel('pw.dotto.netmanager/bridge');
    final requests = <int>[];
    var settings = 0;
    var granted = 1;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(bridge, (
      call,
    ) async {
      if (call.method == 'checkPermissions')
        return (granted & (call.arguments['perms'] as int)) != 0;
      if (call.method == 'requestPermissions')
        requests.add(call.arguments['perms']);
      if (call.method == 'openAppSettings') settings++;
      return null;
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Perms(
          prefs,
          ValueNotifier(true),
          ValueNotifier(true),
          ValueNotifier(0),
          ValueNotifier(true),
          ValueNotifier(false),
          ValueNotifier<Locale?>(null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(find.text('Estado del teléfono'), findsNothing);
    expect(find.text('Ubicación precisa'), findsOneWidget);
    await tester.tap(find.text('Permitir'));
    await tester.pumpAndSettle();
    expect(requests, [2]);
    granted = 3;
    for (var i = 0; i < 3; i++) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }
    expect(requests, [2]);
    expect(find.text('Ubicación precisa'), findsNothing);
    expect(find.text('Ubicación en segundo plano'), findsOneWidget);
    await tester.tap(find.text('Ajustes'));
    await tester.pumpAndSettle();
    expect(settings, 1);
    await tester.tap(find.text('Permitir'));
    await tester.pumpAndSettle();
    expect(requests, [2, 4]);
  });
}
