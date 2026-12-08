import 'package:admin/orders/accept_order_dialog.dart';
import 'package:admin/orders/order_format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'orders_fakes.dart';

/// Selettore d'orario finto: registra il valore iniziale e restituisce [next].
class FakePicker {
  TimeOfDay? next;
  final List<TimeOfDay> initials = [];
  Future<TimeOfDay?> call(BuildContext context, TimeOfDay initial) async {
    initials.add(initial);
    return next;
  }
}

class DialogHost {
  Object? result = #none;
}

Future<DialogHost> openDialog(
  WidgetTester tester, {
  required FakeClock clock,
  required FakePicker picker,
  required Future<Object?> Function(BuildContext) show,
}) async {
  final host = DialogHost();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      clockProvider.overrideWithValue(clock.call),
      timePickerProvider.overrideWithValue(picker.call),
    ],
    child: MaterialApp(
      home: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () async => host.result = await show(context),
            child: const Text('apri'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('apri'));
  await tester.pumpAndSettle();
  return host;
}

FilledButton confirmButton(WidgetTester tester, String label) =>
    tester.widget<FilledButton>(find.widgetWithText(FilledButton, label));

Future<void> pick(WidgetTester tester, FakePicker picker, TimeOfDay time, String button) async {
  picker.next = time;
  await tester.tap(find.text(button));
  await tester.pumpAndSettle();
}

void main() {
  group('AcceptOrderDialog — asap', () {
    final order = buildOrder(timeMode: 'asap', type: 'delivery', address: 'Via Roma 1');

    testWidgets('"Accetta" disabilitato finché non c\'è un orario valido; restituisce l\'orario',
        (tester) async {
      final clock = FakeClock(DateTime(2026, 12, 8, 14, 0));
      final picker = FakePicker();
      final host = await openDialog(tester,
          clock: clock, picker: picker, show: (c) => AcceptOrderDialog.show(c, order));
      expect(confirmButton(tester, 'Accetta').onPressed, isNull);
      await pick(tester, picker, const TimeOfDay(hour: 14, minute: 30), 'Scegli orario');
      expect(find.text('Pronto alle 14:30'), findsOneWidget);
      expect(confirmButton(tester, 'Accetta').onPressed, isNotNull);
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect(host.result, isA<AcceptDecision>());
      expect((host.result as AcceptDecision).promisedTime, DateTime(2026, 12, 8, 14, 30));
    });

    testWidgets('orario passato: messaggio e "Accetta" resta disabilitato', (tester) async {
      final clock = FakeClock(DateTime(2026, 12, 8, 15, 0));
      final picker = FakePicker();
      await openDialog(tester,
          clock: clock, picker: picker, show: (c) => AcceptOrderDialog.show(c, order));
      await pick(tester, picker, const TimeOfDay(hour: 14, minute: 0), 'Scegli orario');
      expect(find.text('L\'orario deve essere futuro'), findsOneWidget);
      expect(confirmButton(tester, 'Accetta').onPressed, isNull);
    });

    testWidgets('scorciatoia +20 min', (tester) async {
      final clock = FakeClock(DateTime(2026, 12, 8, 14, 0));
      final host = await openDialog(tester,
          clock: clock, picker: FakePicker(), show: (c) => AcceptOrderDialog.show(c, order));
      await tester.tap(find.text('+20 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect((host.result as AcceptDecision).promisedTime, DateTime(2026, 12, 8, 14, 20));
    });

    testWidgets('domani: mostra data e ora; valore iniziale valido dopo le 23:40', (tester) async {
      final clock = FakeClock(DateTime(2026, 12, 8, 23, 45));
      final picker = FakePicker();
      final host = await openDialog(tester,
          clock: clock, picker: picker, show: (c) => AcceptOrderDialog.show(c, order));
      await pick(tester, picker, const TimeOfDay(hour: 0, minute: 20), 'Scegli orario');
      expect(picker.initials.single, const TimeOfDay(hour: 0, minute: 5));
      expect(resolvePromisedTime(clock.now, picker.initials.single), isNotNull);
      expect(find.text('Pronto domani alle 00:20 (09/12 00:20)'), findsOneWidget);
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect((host.result as AcceptDecision).promisedTime, DateTime(2026, 12, 9, 0, 20));
    });

    testWidgets('l\'orario scelto ricontrollato alla conferma (stillFuture)', (tester) async {
      final clock = FakeClock(DateTime(2026, 12, 8, 14, 0));
      final picker = FakePicker();
      final host = await openDialog(tester,
          clock: clock, picker: picker, show: (c) => AcceptOrderDialog.show(c, order));
      await pick(tester, picker, const TimeOfDay(hour: 14, minute: 10), 'Scegli orario');
      clock.now = DateTime(2026, 12, 8, 14, 11);
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect(host.result, #none); // dialogo ancora aperto
      expect(find.text('L\'orario deve essere futuro'), findsOneWidget);
      expect(confirmButton(tester, 'Accetta').onPressed, isNull);
    });

    testWidgets('"Indietro" restituisce null', (tester) async {
      final host = await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 14, 0)),
          picker: FakePicker(),
          show: (c) => AcceptOrderDialog.show(c, order));
      await tester.tap(find.text('Indietro'));
      await tester.pumpAndSettle();
      expect(host.result, isNull);
    });
  });

  group('AcceptOrderDialog — scheduled', () {
    final order = buildOrder(requested: DateTime(2026, 12, 8, 19, 30));

    testWidgets('abilitato subito, mostra l\'orario richiesto, senza orario esplicito',
        (tester) async {
      final host = await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 18, 0)),
          picker: FakePicker(),
          show: (c) => AcceptOrderDialog.show(c, order));
      expect(find.text('Richiesto per le 19:30'), findsOneWidget);
      expect(find.text('Cambia orario'), findsOneWidget);
      expect(confirmButton(tester, 'Accetta').onPressed, isNotNull);
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect(host.result, isA<AcceptDecision>());
      expect((host.result as AcceptDecision).promisedTime, isNull);
    });

    testWidgets('"Cambia orario" valido -> restituisce il nuovo orario', (tester) async {
      final picker = FakePicker();
      final host = await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 18, 0)),
          picker: picker,
          show: (c) => AcceptOrderDialog.show(c, order));
      await pick(tester, picker, const TimeOfDay(hour: 19, minute: 45), 'Cambia orario');
      expect(picker.initials.single, const TimeOfDay(hour: 19, minute: 30));
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect((host.result as AcceptDecision).promisedTime, DateTime(2026, 12, 8, 19, 45));
    });

    testWidgets('cambio a un orario non valido rifiutato', (tester) async {
      final picker = FakePicker();
      await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 18, 0)),
          picker: picker,
          show: (c) => AcceptOrderDialog.show(c, order));
      await pick(tester, picker, const TimeOfDay(hour: 17, minute: 0), 'Cambia orario');
      expect(find.text('L\'orario deve essere futuro'), findsOneWidget);
      expect(confirmButton(tester, 'Accetta').onPressed, isNull);
    });

    testWidgets('orario richiesto già passato: obbliga a scegliere un nuovo orario',
        (tester) async {
      final picker = FakePicker();
      final host = await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 19, 40)),
          picker: picker,
          show: (c) => AcceptOrderDialog.show(c, order));
      expect(find.textContaining('già passato'), findsOneWidget);
      expect(confirmButton(tester, 'Accetta').onPressed, isNull);
      await pick(tester, picker, const TimeOfDay(hour: 20, minute: 0), 'Scegli orario');
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect((host.result as AcceptDecision).promisedTime, DateTime(2026, 12, 8, 20, 0));
    });

    testWidgets('orario richiesto scaduto mentre il dialogo è aperto -> obbliga a sceglierne uno',
        (tester) async {
      final clock = FakeClock(DateTime(2026, 12, 8, 19, 29));
      final host = await openDialog(tester,
          clock: clock, picker: FakePicker(), show: (c) => AcceptOrderDialog.show(c, order));
      clock.now = DateTime(2026, 12, 8, 19, 31);
      await tester.tap(find.text('Accetta'));
      await tester.pumpAndSettle();
      expect(host.result, #none);
      expect(find.textContaining('già passato'), findsOneWidget);
      expect(confirmButton(tester, 'Accetta').onPressed, isNull);
    });
  });

  group('PromisedTimeDialog', () {
    final order = buildOrder(
        timeMode: 'asap', status: 'in_preparazione', promised: DateTime(2026, 12, 8, 20, 0));

    testWidgets('mostra l\'orario attuale; salva solo un orario valido e diverso', (tester) async {
      final picker = FakePicker();
      final host = await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 19, 0)),
          picker: picker,
          show: (c) => PromisedTimeDialog.show(c, order));
      expect(find.text('Orario attuale: 20:00'), findsOneWidget);
      expect(confirmButton(tester, 'Salva').onPressed, isNull);
      await pick(tester, picker, const TimeOfDay(hour: 20, minute: 0), 'Scegli orario');
      expect(confirmButton(tester, 'Salva').onPressed, isNull); // uguale all'attuale
      await pick(tester, picker, const TimeOfDay(hour: 18, minute: 0), 'Scegli orario');
      expect(find.text('L\'orario deve essere futuro'), findsOneWidget);
      expect(confirmButton(tester, 'Salva').onPressed, isNull);
      await pick(tester, picker, const TimeOfDay(hour: 20, minute: 15), 'Scegli orario');
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(host.result, DateTime(2026, 12, 8, 20, 15));
    });

    testWidgets('domani mostrato con data; valore iniziale valido dopo le 23:40', (tester) async {
      final picker = FakePicker();
      final lateOrder = buildOrder(
          timeMode: 'asap', status: 'accettato', promised: DateTime(2026, 12, 8, 23, 55));
      await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 23, 50)),
          picker: picker,
          show: (c) => PromisedTimeDialog.show(c, lateOrder));
      await pick(tester, picker, const TimeOfDay(hour: 0, minute: 20), 'Scegli orario');
      expect(picker.initials.single, const TimeOfDay(hour: 0, minute: 10));
      expect(resolvePromisedTime(DateTime(2026, 12, 8, 23, 50), picker.initials.single),
          DateTime(2026, 12, 9, 0, 10));
      expect(find.text('Pronto domani alle 00:20 (09/12 00:20)'), findsOneWidget);
    });

    testWidgets('"Indietro" -> null', (tester) async {
      final host = await openDialog(tester,
          clock: FakeClock(DateTime(2026, 12, 8, 19, 0)),
          picker: FakePicker(),
          show: (c) => PromisedTimeDialog.show(c, order));
      await tester.tap(find.text('Indietro'));
      await tester.pumpAndSettle();
      expect(host.result, isNull);
    });
  });
}
