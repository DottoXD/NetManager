import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:netmanager/components/dialogs/speedtest/data_warning.dart';
import 'package:netmanager/l10n/app_localizations.dart';

void main() {
  for (final minutes in <int?>[null, 15]) {
    testWidgets('Mobile data requires explicit consent ($minutes)', (
      tester,
    ) async {
      bool? consent;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  consent = await confirmMobileData(context, minutes: minutes);
                },
                child: const Text('Test'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final action in [
        'Cancelar',
        'back',
        minutes == null ? 'Iniciar prueba de velocidad' : 'Programar',
      ]) {
        consent = null;
        await tester.tap(find.text('Test'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Wi-Fi'), findsOneWidget);
        expect(
          find.textContaining('15 min'),
          minutes == null ? findsNothing : findsOneWidget,
        );
        expect(consent, isNull);
        if (action == 'back') {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(find.text(action));
        }
        await tester.pumpAndSettle();
        expect(consent, action != 'Cancelar' && action != 'back');
      }
    });
  }
}
