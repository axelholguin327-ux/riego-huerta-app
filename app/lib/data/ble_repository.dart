// Modo LOCAL: habla directo con el ESP32 por Bluetooth LE, sin internet.
//
// - Monitoreo libre: el nodo manda su estado cada 2 s.
// - Comandos (regar, modo, umbral): solo con una tarjeta RFID autorizada
//   pasada en el lector, que abre una "sesión" de 5 min en el ESP32.
// Protocolo: JSON de una línea (ver docs/Protocolo_BLE_App_Riego).
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'ble_link.dart';
import 'models.dart';
import 'repository.dart';

/// Estado de la conexión local y de la sesión RFID.
class LocalStatus {
  final bool connected;

  /// true mientras hay una tarjeta autorizada activa (`manual_enabled`).
  final bool authorized;

  /// Segundos que le quedaban a la sesión cuando llegó el dato.
  final int sessionS;
  final DateTime receivedAt;
  final String? cardUid;

  /// Si el ESP32 tiene Wi-Fi en este momento.
  final bool? nodeWifi;

  const LocalStatus({
    required this.connected,
    this.authorized = false,
    this.sessionS = 0,
    required this.receivedAt,
    this.cardUid,
    this.nodeWifi,
  });

  /// Segundos que quedan de sesión, descontando el tiempo transcurrido.
  int secondsLeft(DateTime now) =>
      authorized ? max(0, sessionS - now.difference(receivedAt).inSeconds) : 0;

  LocalStatus copyWith({
    bool? connected,
    bool? authorized,
    int? sessionS,
    DateTime? receivedAt,
    String? cardUid,
    bool clearCard = false,
    bool? nodeWifi,
  }) => LocalStatus(
    connected: connected ?? this.connected,
    authorized: authorized ?? this.authorized,
    sessionS: sessionS ?? this.sessionS,
    receivedAt: receivedAt ?? this.receivedAt,
    cardUid: clearCard ? null : cardUid ?? this.cardUid,
    nodeWifi: nodeWifi ?? this.nodeWifi,
  );
}

/// Evento que avisa el ESP32 (tarjeta leída, sesión cerrada, etc.).
class LocalEvent {
  final String action; // session_open, denied, session_close, ...
  final String? uid;
  final DateTime ts;
  const LocalEvent(this.action, this.uid, this.ts);
}

class BleRepository implements HuertaRepository {
  BleRepository(this._link, {Future<BleLink> Function()? reconnect})
    : _reconnectFn = reconnect {
    _attach();
  }

  BleLink _link;
  final Future<BleLink> Function()? _reconnectFn;
  final _subs = <StreamSubscription<dynamic>>[];

  final _telCtrl = StreamController<Telemetry>.broadcast();
  final _statusCtrl = StreamController<LocalStatus>.broadcast();
  final _eventCtrl = StreamController<LocalEvent>.broadcast();
  Telemetry _last = Telemetry.empty;
  LocalStatus _status = LocalStatus(
    connected: false,
    receivedAt: DateTime.now(),
  );

  final _pending = <int, Completer<Map<String, dynamic>>>{};
  int _nextId = 1;
  bool _closed = false;

  // Historial de esta conexión (no hay servidor en modo local).
  final _soil = <SoilPoint>[];
  final _valveSeries = <int, List<(int, bool)>>{1: [], 2: []};
  final _access = <RfidAccess>[];

  static const commandTimeout = Duration(seconds: 6);

  // ---------------------------------------------------------- conexión ---

  void _attach() {
    _subs.add(_link.lines.listen(_onLine));
    _subs.add(
      _link.connection.listen((c) {
        if (!c) _lost();
      }),
    );
    _setStatus(_status.copyWith(connected: true, receivedAt: DateTime.now()));
    // Pide el estado actual sin esperar los 2 s del envío periódico.
    unawaited(
      _link.send(jsonEncode({'method': 'getStatus'})).catchError((_) {}),
    );
  }

  void _lost() {
    // Al perder el Bluetooth, el ESP32 cierra la sesión RFID.
    _setStatus(
      _status.copyWith(connected: false, authorized: false, clearCard: true),
    );
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(
          const AppException('Se perdió la conexión Bluetooth', network: true),
        );
      }
    }
    _pending.clear();
  }

  /// Vuelve a buscar y conectar el nodo (después de perder la señal).
  Future<void> reconnect() async {
    final fn = _reconnectFn;
    if (fn == null) throw const AppException('No se puede reconectar');
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    unawaited(_link.close().catchError((_) {}));
    _link = await fn();
    _attach();
  }

  LocalStatus get statusNow => _status;

  Stream<LocalStatus> status() async* {
    yield _status;
    yield* _statusCtrl.stream;
  }

  Stream<LocalEvent> events() => _eventCtrl.stream;

  void _setStatus(LocalStatus s) {
    _status = s;
    if (!_statusCtrl.isClosed) _statusCtrl.add(s);
  }

  // ---------------------------------------------------------- mensajes ---

  void _onLine(String line) {
    final Object? j;
    try {
      j = jsonDecode(line);
    } catch (_) {
      return; // línea incompleta o corrupta: se ignora
    }
    if (j is! Map<String, dynamic>) return;
    switch (j['type']) {
      case 'telemetry':
        _onTelemetry(j);
      case 'event':
        _onEvent(j);
      case 'rpc':
        final id = (j['id'] as num?)?.toInt();
        final c = id == null ? null : _pending.remove(id);
        if (c != null && !c.isCompleted) c.complete(j);
    }
  }

  void _onTelemetry(Map<String, dynamic> j) {
    final now = DateTime.now();
    double? d(String k) => (j[k] as num?)?.toDouble();
    int? i(String k) => (j[k] as num?)?.round();
    bool b(String k, bool prev) => j[k] is bool ? j[k] as bool : prev;

    final t = Telemetry(
      tempC: d('temp_c') ?? _last.tempC,
      humAmb: d('hum_amb') ?? _last.humAmb,
      soil1: i('soil1') ?? _last.soil1,
      soil2: i('soil2') ?? _last.soil2,
      valve1: b('valve1', _last.valve1),
      valve2: b('valve2', _last.valve2),
      pump: b('pump', _last.pump),
      mode: j['mode'] as String? ?? _last.mode,
      threshold: i('soil_threshold_pct') ?? _last.threshold,
      updatedAt: now,
    );

    // Historial: un punto de humedad cada 10 s y los cambios de válvula.
    if (_soil.isEmpty || now.difference(_soil.last.ts).inSeconds >= 10) {
      _soil.add(SoilPoint(now, t.soil1?.toDouble(), t.soil2?.toDouble()));
    }
    for (final z in [1, 2]) {
      final s = _valveSeries[z]!;
      if (s.isEmpty || s.last.$2 != t.valve(z)) {
        s.add((now.millisecondsSinceEpoch, t.valve(z)));
      }
    }

    _last = t;
    if (!_telCtrl.isClosed) _telCtrl.add(t);

    final auth = j['manual_enabled'] == true;
    _setStatus(
      _status.copyWith(
        connected: true,
        authorized: auth,
        sessionS: i('session_s') ?? 0,
        receivedAt: now,
        clearCard: !auth,
        nodeWifi: j['wifi'] as bool?,
      ),
    );
  }

  void _onEvent(Map<String, dynamic> j) {
    final action = j['action'] as String? ?? '';
    final uid = j['uid'] as String?;
    final now = DateTime.now();
    switch (action) {
      case 'session_open':
        _access.insert(
          0,
          RfidAccess(ts: now, uid: uid ?? '?', authorized: true),
        );
        _setStatus(
          _status.copyWith(
            authorized: true,
            sessionS: 300,
            receivedAt: now,
            cardUid: uid,
          ),
        );
      case 'denied':
        _access.insert(
          0,
          RfidAccess(ts: now, uid: uid ?? '?', authorized: false),
        );
      case 'session_close' || 'session_expired' || 'ble_desconectado':
        _setStatus(_status.copyWith(authorized: false, clearCard: true));
    }
    if (!_eventCtrl.isClosed) _eventCtrl.add(LocalEvent(action, uid, now));
  }

  /// Manda un comando y espera la respuesta con el mismo id.
  Future<Map<String, dynamic>> _command(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (!_status.connected) {
      throw const AppException(
        'Bluetooth desconectado. Acércate al nodo y reconecta.',
        network: true,
      );
    }
    final id = _nextId++;
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    try {
      await _link.send(
        jsonEncode({'id': id, 'method': method, 'params': params}),
      );
      final r = await c.future.timeout(commandTimeout);
      if (r['ok'] != true) throw AppException(_errorText(r['error']));
      return r;
    } on TimeoutException {
      throw const AppException(
        'El nodo no respondió por Bluetooth',
        network: true,
      );
    } finally {
      _pending.remove(id);
    }
  }

  static String _errorText(Object? e) => switch (e) {
    'sin_autorizacion' =>
      'Pasa una tarjeta autorizada por el lector RFID para controlar el riego.',
    'zona_invalida' => 'Zona no válida',
    'modo_invalido' => 'Modo no válido',
    'umbral_invalido' => 'El umbral debe estar entre 5 y 90 %',
    _ => 'El nodo rechazó el comando ($e)',
  };

  // ------------------------------------------------------- repositorio ---

  @override
  String get userName => 'Modo local';
  @override
  String get userEmail => 'Bluetooth · ${BleProtocol.deviceName}';
  @override
  bool get isDemo => false;
  @override
  bool get isVisitor => false;
  @override
  bool get isLocal => true;

  @override
  Future<DeviceInfo> device() async => DeviceInfo(
    id: 'ble',
    name: '${BleProtocol.deviceName} (Bluetooth)',
    active: _status.connected,
    lastActivity: _last.updatedAt,
  );

  @override
  Stream<bool> serverReachable() async* {
    yield _status.connected;
    yield* _statusCtrl.stream.map((s) => s.connected).distinct();
  }

  @override
  Stream<Telemetry> telemetry() async* {
    yield _last;
    yield* _telCtrl.stream;
  }

  @override
  Future<void> setIrrigation(int zone, bool state, int durationS) async {
    await _command('setIrrigation', {
      'zone': zone,
      'state': state,
      if (state) 'duration_s': durationS.clamp(1, 600),
    });
  }

  @override
  Future<bool> setMode(String mode) async {
    await _command('setMode', {'mode': mode});
    return true;
  }

  @override
  Future<void> setThreshold(int pct) async {
    await _command('setThreshold', {'value': pct.clamp(5, 90)});
  }

  // Las alarmas las genera el Rule Engine de ThingsBoard: sin internet no hay.
  @override
  Future<List<AlarmItem>> alarms() async => const [];
  @override
  Future<void> ackAlarm(String id) async {}

  @override
  Future<List<SoilPoint>> soilHistory(Duration range) async {
    final from = DateTime.now().subtract(range);
    return _soil.where((p) => p.ts.isAfter(from)).toList();
  }

  @override
  Future<List<IrrigationEvent>> irrigationEvents(Duration range) async {
    final from = DateTime.now().subtract(range);
    final out = [
      for (final z in [1, 2]) ...deriveIrrigationEvents(z, _valveSeries[z]!),
    ].where((e) => e.start.isAfter(from)).toList();
    out.sort((a, b) => b.start.compareTo(a.start));
    return out;
  }

  @override
  Future<List<RfidAccess>> rfidAccesses({int limit = 20}) async =>
      _access.take(limit).toList();

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_telCtrl.close());
    unawaited(_statusCtrl.close());
    unawaited(_eventCtrl.close());
    unawaited(_link.close().catchError((_) {}));
  }
}
