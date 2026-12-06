// Pruebas del modo local (Bluetooth) con un ESP32 simulado que sigue el
// mismo protocolo que el firmware 0.6 (sketch_riego_fisico_v3_ble.ino).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:huerta_manzanos/data/ble_link.dart';
import 'package:huerta_manzanos/data/ble_repository.dart';
import 'package:huerta_manzanos/data/models.dart';
import 'package:huerta_manzanos/data/repository.dart';
import 'package:huerta_manzanos/main.dart';
import 'package:huerta_manzanos/state/providers.dart';

/// ESP32 falso: responde como el firmware (sesión RFID para los comandos).
class FakeEsp32 implements BleLink {
  final _lines = StreamController<String>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final sent = <Map<String, dynamic>>[];
  bool session = false, v1 = false, v2 = false;
  String mode = 'auto';
  int threshold = 30;

  void _emit(Map<String, dynamic> m) =>
      scheduleMicrotask(() => _lines.add(jsonEncode(m)));

  void telemetry() => _emit({
    'type': 'telemetry',
    'temp_c': 24.6,
    'hum_amb': 50.2,
    'soil1': 45,
    'soil2': 50,
    'valve1': v1,
    'valve2': v2,
    'pump': v1 || v2,
    'mode': mode,
    'soil_threshold_pct': threshold,
    'manual_enabled': session,
    'session_s': session ? 300 : 0,
    'wifi': false,
  });

  /// Simula pasar una tarjeta por el lector RC522.
  void card(String uid, {bool authorized = true}) {
    if (authorized) {
      session = true;
      _emit({
        'type': 'event',
        'action': 'session_open',
        'source': 'rfid',
        'uid': uid,
        'ok': true,
      });
    } else {
      _emit({
        'type': 'event',
        'action': 'denied',
        'source': 'rfid',
        'uid': uid,
        'ok': false,
      });
    }
    telemetry();
  }

  void dropConnection() {
    session = false;
    _conn.add(false);
  }

  @override
  Stream<String> get lines => _lines.stream;
  @override
  Stream<bool> get connection => _conn.stream;

  @override
  Future<void> send(String line) async {
    final m = jsonDecode(line) as Map<String, dynamic>;
    sent.add(m);
    if (m['method'] == 'getStatus') return telemetry();
    final res = <String, dynamic>{
      'type': 'rpc',
      'method': m['method'],
      'id': m['id'],
    };
    final p = (m['params'] as Map?) ?? const {};
    if (!session) {
      res.addAll({'ok': false, 'error': 'sin_autorizacion'});
    } else {
      switch (m['method']) {
        case 'setIrrigation':
          if (p['zone'] == 1) v1 = p['state'] as bool;
          if (p['zone'] == 2) v2 = p['state'] as bool;
        case 'setMode':
          mode = p['mode'] as String;
        case 'setThreshold':
          threshold = p['value'] as int;
      }
      res['ok'] = true;
    }
    _emit(res);
    telemetry();
  }

  @override
  Future<void> close() async {}
}

void main() {
  test('junta los trozos de 20 bytes hasta el salto de línea', () {
    final buf = BleLineBuffer();
    final msg = utf8.encode(
      '{"type":"telemetry","soil1":45,"mode":"auto"}\n{"type":"ev',
    );
    final out = <String>[];
    for (var i = 0; i < msg.length; i += 20) {
      out.addAll(
        buf.add(msg.sublist(i, i + 20 > msg.length ? msg.length : i + 20)),
      );
    }
    expect(out, ['{"type":"telemetry","soil1":45,"mode":"auto"}']);
    expect(buf.add(utf8.encode('ent"}\r\n')), ['{"type":"event"}']);
  });

  group('Repositorio Bluetooth', () {
    late FakeEsp32 esp;
    late BleRepository repo;
    setUp(() {
      esp = FakeEsp32();
      repo = BleRepository(esp);
    });
    tearDown(() => repo.close());

    test('monitorea sin tarjeta: lee la telemetría del nodo', () async {
      final t = await repo.telemetry().firstWhere((t) => t.soil1 != null);
      expect(t.soil1, 45);
      expect(t.tempC, 24.6);
      expect(t.mode, 'auto');
      expect(esp.sent.first['method'], 'getStatus');
      expect(repo.statusNow.connected, isTrue);
      expect(repo.statusNow.authorized, isFalse);
    });

    test('sin tarjeta el nodo rechaza los comandos', () async {
      await expectLater(
        repo.setIrrigation(1, true, 60),
        throwsA(
          isA<AppException>().having(
            (e) => e.message,
            'mensaje',
            contains('tarjeta autorizada'),
          ),
        ),
      );
      expect(esp.v1, isFalse);
    });

    test('con tarjeta autorizada se habilita el control local', () async {
      esp.card('DB73F306');
      final st = await repo.status().firstWhere((s) => s.authorized);
      expect(st.cardUid, 'DB73F306');
      expect(st.secondsLeft(DateTime.now()), greaterThan(290));

      await repo.setIrrigation(1, true, 60);
      expect(esp.v1, isTrue);
      expect(esp.sent.last['params'], {
        'zone': 1,
        'state': true,
        'duration_s': 60,
      });
      await repo.setMode('manual');
      await repo.setThreshold(35);
      expect(esp.mode, 'manual');
      expect(esp.threshold, 35);

      final accesses = await repo.rfidAccesses();
      expect(accesses.single.authorized, isTrue);
    });

    test('tarjeta denegada queda en el historial', () async {
      esp.card('69404E06', authorized: false);
      final e = await repo.events().first;
      expect(e.action, 'denied');
      expect((await repo.rfidAccesses()).single.authorized, isFalse);
    });

    test('al perder el Bluetooth se cierra la sesión', () async {
      esp.card('DB73F306');
      await repo.status().firstWhere((s) => s.authorized);
      esp.dropConnection();
      final st = await repo.status().firstWhere((s) => !s.connected);
      expect(st.authorized, isFalse);
      await expectLater(
        repo.setIrrigation(1, true, 30),
        throwsA(isA<AppException>()),
      );
    });
  });

  group('Interfaz en modo local', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    testWidgets(
      'pide tarjeta, riega y muestra la cuenta regresiva aun sin conexión',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2600);
        tester.view.devicePixelRatio = 2.75;
        addTearDown(tester.view.reset);
        _esp = FakeEsp32();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [authProvider.overrideWith(_LocalAuth.new)],
            child: const HuertaApp(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('RiegoHuerta · Bluetooth'), findsOneWidget);

        await tester.tap(find.text('Riego'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Pasa tu tarjeta por el lector'), findsOneWidget);
        final regar = find.widgetWithText(FilledButton, 'Regar').first;
        expect(tester.widget<FilledButton>(regar).onPressed, isNull);

        _esp.card('DB73F306');
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Control local habilitado'), findsOneWidget);
        expect(tester.widget<FilledButton>(regar).onPressed, isNotNull);

        await tester.tap(regar);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.widgetWithText(FilledButton, 'Regar').last);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Riego en curso'), findsOneWidget);
        expect(find.textContaining('de 1:00'), findsOneWidget);

        // Se pierde la conexión a mitad del riego: el contador sigue.
        _esp.dropConnection();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Bluetooth desconectado'), findsOneWidget);
        expect(find.textContaining('de 1:00'), findsOneWidget);
        expect(
          find.text('El contador sigue en el teléfono aunque no haya red.'),
          findsOneWidget,
        );

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 7));
      },
    );
  });
}

late FakeEsp32 _esp;

class _LocalAuth extends AuthController {
  @override
  Future<HuertaRepository?> build() async => BleRepository(_esp);
}
