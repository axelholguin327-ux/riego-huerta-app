// Capturas para la presentación: Monitoreo, Control de riego y Modo local.
//   flutter test integration_test/capturas_presentacion_test.dart -d windows
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:huerta_manzanos/data/ble_repository.dart';
import 'package:huerta_manzanos/data/repository.dart';
import 'package:huerta_manzanos/main.dart';
import 'package:huerta_manzanos/state/providers.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../test/support/fake_esp32.dart';

const _out = String.fromEnvironment(
  'OUT',
  defaultValue: 'capturas/presentacion',
);
final _key = GlobalKey();
final _esp = FakeEsp32();

class _LocalAuth extends AuthController {
  @override
  Future<HuertaRepository?> build() async => BleRepository(_esp);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> wait(WidgetTester t, [int ms = 600]) async {
    await t.runAsync(() => Future.delayed(Duration(milliseconds: ms)));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    // Quita los avisos (snackbars) para que no tapen la pantalla.
    final nav = find.byType(NavigationBar);
    if (nav.evaluate().isNotEmpty) {
      ScaffoldMessenger.of(t.element(nav)).clearSnackBars();
    }
    await wait(t, 500);
    final b = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = await t.runAsync(() async {
      final img = await b.toImage(pixelRatio: 3);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer
          .asUint8List();
    });
    File('$_out/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!);
  }

  Future<void> tap(WidgetTester t, Finder f, {int ms = 600}) async {
    await t.tap(f.first);
    await wait(t, ms);
  }

  Future<void> scrollTo(WidgetTester t, String text, double align) async {
    await t.runAsync(
      () => Scrollable.ensureVisible(
        t.element(find.text(text).first),
        alignment: align,
      ),
    );
    await wait(t, 300);
  }

  testWidgets('capturas de la presentación', (t) async {
    await initializeDateFormatting('es_MX');
    t.view.physicalSize = const Size(780, 1688);
    t.view.devicePixelRatio = 2;

    // 1 y 2: modo demo (mismo aspecto que con el nodo real).
    await t.pumpWidget(
      RepaintBoundary(
        key: _key,
        child: const ProviderScope(child: HuertaApp()),
      ),
    );
    await wait(t, 1500);
    await tap(t, find.text('Entrar en modo demo (sin el nodo)'), ms: 2500);
    await shot(t, '1_monitoreo');

    await tap(t, find.text('Riego'));
    await tap(t, find.text('Regar'));
    await tap(t, find.widgetWithText(FilledButton, 'Regar').last, ms: 4000);
    await scrollTo(t, 'Duración del riego manual', 0.08);
    await shot(t, '2_control_riego');

    // 3: modo local por Bluetooth, con la tarjeta RFID ya pasada.
    await t.pumpWidget(const SizedBox());
    await wait(t, 300);
    await t.pumpWidget(
      RepaintBoundary(
        key: _key,
        child: ProviderScope(
          overrides: [authProvider.overrideWith(_LocalAuth.new)],
          child: const HuertaApp(),
        ),
      ),
    );
    await wait(t, 1500);
    await tap(t, find.text('Riego'));
    _esp.card('DB73F306');
    await wait(t, 800);
    await tap(t, find.text('Regar'));
    await tap(t, find.widgetWithText(FilledButton, 'Regar').last, ms: 4000);
    await shot(t, '3_modo_local');
  });
}
