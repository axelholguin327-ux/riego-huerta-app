// Capa de lógica y estado (Riverpod). Las pantallas solo leen estos
// providers y llaman a sus métodos; no hablan directo con ThingsBoard.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../config.dart';
import '../data/ble_connect.dart';
import '../data/ble_repository.dart';
import '../data/demo_repository.dart';
import '../data/local_cache.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/thingsboard_repository.dart';
import '../services/notifications.dart';

// ------------------------------------------------------------------ sesión ---

const _storage = FlutterSecureStorage();
const _sessionKey = 'tb_session';
const _noAutoVisitorKey = 'sin_visitante_auto';

/// Caché local (se abre una sola vez).
final Future<LocalCache> _cache = LocalCache.open();

/// Repositorio activo: null = sin sesión.
class AuthController extends AsyncNotifier<HuertaRepository?> {
  @override
  Future<HuertaRepository?> build() async {
    // Restaura la sesión guardada (token cifrado en el dispositivo).
    try {
      final saved = await _storage.read(key: _sessionKey);
      if (saved == null) {
        // QR de la feria: .../webapp/?visitante entra directo como visitante.
        // Si en este navegador ya se cerró sesión, no vuelve a entrar solo
        // (por ejemplo, si la app de inicio del iPhone se guardó con ?visitante).
        if (kIsWeb &&
            AppConfig.visitorEnabled &&
            Uri.base.queryParameters.containsKey('visitante') &&
            await _storage.read(key: _noAutoVisitorKey) == null) {
          return await _openWith(
            AppConfig.visitorEmail,
            AppConfig.visitorPassword,
          );
        }
        return null;
      }
      final j = jsonDecode(saved) as Map<String, dynamic>;
      return await ThingsBoardRepository.open(
        TbSession(j['token'] as String, j['refreshToken'] as String),
        onSession: _save,
        cache: await _cache,
      );
    } catch (_) {
      try {
        await _storage.delete(key: _sessionKey);
      } catch (_) {}
      return null;
    }
  }

  Future<void> _save(TbSession s) => _storage.write(
    key: _sessionKey,
    value: jsonEncode({'token': s.token, 'refreshToken': s.refreshToken}),
  );

  Future<HuertaRepository> _openWith(String email, String password) async {
    final session = await ThingsBoardRepository.login(email, password);
    final repo = await ThingsBoardRepository.open(
      session,
      onSession: _save,
      cache: await _cache,
    );
    await _save(session);
    return repo;
  }

  /// Inicia sesión con un usuario de ThingsBoard. Lanza [AppException] si falla.
  Future<void> login(String email, String password) async =>
      state = AsyncData(await _openWith(email, password));

  /// Entra con el usuario de visitante configurado para la feria.
  Future<void> loginVisitor() =>
      login(AppConfig.visitorEmail, AppConfig.visitorPassword);

  void demo({bool visitor = false}) =>
      state = AsyncData(DemoRepository(isVisitor: visitor));

  /// Modo local: busca el nodo por Bluetooth y se conecta (sin internet).
  /// No toca la sesión de ThingsBoard guardada: al salir del modo local se
  /// vuelve a ella.
  Future<void> local() async {
    final link = await connectBle();
    final prev = state.value;
    state = AsyncData(BleRepository(link, reconnect: connectBle));
    unawaited(prev?.close().catchError((_) {}));
  }

  Future<void> logout() async {
    final repo = state.value;
    if (repo != null && repo.isLocal) {
      // Sale del modo local: desconecta el Bluetooth y regresa a la sesión
      // remota guardada (o al login si no había).
      unawaited(repo.close().catchError((_) {}));
      ref.invalidateSelf();
      return;
    }
    state = const AsyncData(null); // primero sale a la pantalla de login
    unawaited(repo?.close().catchError((_) {}));
    try {
      await _storage.delete(key: _sessionKey);
      if (kIsWeb) await _storage.write(key: _noAutoVisitorKey, value: '1');
      await (await _cache).clear();
    } catch (_) {}
  }
}

final authProvider = AsyncNotifierProvider<AuthController, HuertaRepository?>(
  AuthController.new,
);

/// Repositorio de la sesión actual (solo se usa en pantallas con sesión).
final repoProvider = Provider<HuertaRepository>((ref) {
  final repo = ref.watch(authProvider).value;
  if (repo == null) throw StateError('Sin sesión');
  return repo;
});

final isVisitorProvider = Provider<bool>(
  (ref) => ref.watch(repoProvider).isVisitor,
);

// ----------------------------------------------------- modo local (BLE) ---

/// true si este teléfono puede usar el modo local por Bluetooth.
final bleAvailableProvider = FutureProvider<bool>((_) => bleAvailable());

final isLocalProvider = Provider<bool>(
  (ref) => ref.watch(repoProvider).isLocal,
);

/// Conexión Bluetooth y sesión RFID (null fuera del modo local).
final localStatusProvider = StreamProvider<LocalStatus?>((ref) {
  final repo = ref.watch(repoProvider);
  return repo is BleRepository ? repo.status() : Stream.value(null);
});

/// Avisos del lector RFID en modo local (tarjeta aceptada, denegada...).
final localEventsProvider = StreamProvider<LocalEvent>((ref) {
  final repo = ref.watch(repoProvider);
  return repo is BleRepository ? repo.events() : const Stream.empty();
});

// ------------------------------------------------- contador de riego ---

/// Riego en curso iniciado desde la app: cuándo empezó y cuándo termina.
class IrrigationTimer {
  final DateTime start;
  final DateTime end;
  const IrrigationTimer(this.start, this.end);
  Duration get total => end.difference(start);
}

/// Lleva la cuenta regresiva de cada zona en el teléfono. Sigue contando
/// aunque se pierda la conexión: el ESP32 apaga la válvula a tiempo por su
/// cuenta, y al reconectar la telemetría confirma que se cerró.
class IrrigationTimersController extends Notifier<Map<int, IrrigationTimer>> {
  @override
  Map<int, IrrigationTimer> build() {
    ref.watch(
      authProvider.select((a) => a.value),
    ); // se reinicia al cambiar de sesión
    return const {};
  }

  void start(int zone, int seconds, {DateTime? now}) {
    final t = now ?? DateTime.now();
    state = {
      ...state,
      zone: IrrigationTimer(t, t.add(Duration(seconds: seconds))),
    };
  }

  void stop(int zone) => state = {...state}..remove(zone);
}

final irrigationTimersProvider =
    NotifierProvider<IrrigationTimersController, Map<int, IrrigationTimer>>(
      IrrigationTimersController.new,
    );

// ------------------------------------------------------------- telemetría ---

final telemetryProvider = StreamProvider<Telemetry>(
  (ref) => ref.watch(repoProvider).telemetry(),
);

/// Reloj que avanza cada 5 s para "hace X s" y para detectar el nodo
/// desconectado.
final clockProvider = StreamProvider<DateTime>((ref) async* {
  yield DateTime.now();
  yield* Stream.periodic(const Duration(seconds: 5), (_) => DateTime.now());
});

final nodeOnlineProvider = Provider<bool>((ref) {
  final t = ref.watch(telemetryProvider).value;
  final now = ref.watch(clockProvider).value ?? DateTime.now();
  if (ref.watch(repoProvider).isDemo) return true;
  // Sin conexión al servidor no se pueden confirmar comandos.
  if (ref.watch(serverReachableProvider).value == false) return false;
  return t != null && t.isOnline(now, AppConfig.offlineAfter);
});

/// false cuando el teléfono no logra comunicarse con ThingsBoard.
final serverReachableProvider = StreamProvider<bool>(
  (ref) => ref.watch(repoProvider).serverReachable(),
);

final deviceProvider = FutureProvider<DeviceInfo>(
  (ref) => ref.watch(repoProvider).device(),
);

// --------------------------------------------------------------- alarmas ---

class AlarmsController extends AsyncNotifier<List<AlarmItem>> {
  Timer? _timer;
  Set<String>?
  _knownActive; // alarmas activas ya vistas (para notificar solo las nuevas)

  @override
  Future<List<AlarmItem>> build() async {
    final repo = ref.watch(repoProvider);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    ref.onDispose(() => _timer?.cancel());
    _knownActive = null;
    final list = await repo.alarms();
    _notifyNew(list);
    return list;
  }

  Future<void> refresh() async {
    final repo = ref.read(repoProvider);
    final next = await AsyncValue.guard(repo.alarms);
    if (next.hasValue) _notifyNew(next.value!);
    // Si falla una actualización, se conserva la lista anterior.
    if (next.hasValue || !state.hasValue) state = next;
  }

  void _notifyNew(List<AlarmItem> list) {
    final active = {
      for (final a in list)
        if (a.isActive && !a.isAcknowledged) a.id,
    };
    final known = _knownActive;
    _knownActive = active;
    if (known == null) return; // primera carga: no notificar lo que ya existía
    for (final a in list) {
      if (active.contains(a.id) && !known.contains(a.id)) {
        AlarmNotifier.instance.showAlarm(a, AppConfig.deviceName);
      }
    }
  }

  Future<void> acknowledge(String id) async {
    await ref.read(repoProvider).ackAlarm(id);
    await refresh();
  }
}

final alarmsProvider = AsyncNotifierProvider<AlarmsController, List<AlarmItem>>(
  AlarmsController.new,
);

final activeAlarmsProvider = Provider<List<AlarmItem>>(
  (ref) => (ref.watch(alarmsProvider).value ?? const [])
      .where((a) => a.isActive)
      .toList(),
);

// ------------------------------------------------------------- historial ---

enum HistoryRange {
  hour('1 h', Duration(hours: 1)),
  day('24 h', Duration(hours: 24)),
  week('7 d', Duration(days: 7));

  const HistoryRange(this.label, this.duration);
  final String label;
  final Duration duration;
}

final soilHistoryProvider =
    FutureProvider.family<List<SoilPoint>, HistoryRange>(
      (ref, r) => ref.watch(repoProvider).soilHistory(r.duration),
    );

final irrigationEventsProvider =
    FutureProvider.family<List<IrrigationEvent>, HistoryRange>(
      (ref, r) => ref.watch(repoProvider).irrigationEvents(r.duration),
    );

final rfidAccessProvider = FutureProvider<List<RfidAccess>>(
  (ref) => ref.watch(repoProvider).rfidAccesses(),
);
