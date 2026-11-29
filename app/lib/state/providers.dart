// Capa de lógica y estado (Riverpod). Las pantallas solo leen estos
// providers y llaman a sus métodos; no hablan directo con ThingsBoard.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../config.dart';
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

  Future<void> logout() async {
    final repo = state.value;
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

// --------------------------------------------------------------- tarjetas ---

class RfidCardsController extends AsyncNotifier<List<RfidCard>> {
  @override
  Future<List<RfidCard>> build() => ref.watch(repoProvider).rfidCards();

  Future<void> _save(List<RfidCard> cards) async {
    await ref.read(repoProvider).saveRfidCards(cards);
    state = AsyncData(cards);
  }

  Future<void> add(RfidCard card) async {
    final current = state.value ?? await future;
    if (current.any((c) => c.uid == card.uid)) {
      throw AppException('La tarjeta ${card.uid} ya está registrada');
    }
    await _save([...current, card]);
  }

  Future<void> toggle(String uid) async {
    final current = state.value ?? const [];
    await _save([
      for (final c in current) c.uid == uid ? c.copyWith(active: !c.active) : c,
    ]);
  }

  Future<void> remove(String uid) async {
    final current = state.value ?? const [];
    await _save(current.where((c) => c.uid != uid).toList());
  }
}

final rfidCardsProvider =
    AsyncNotifierProvider<RfidCardsController, List<RfidCard>>(
      RfidCardsController.new,
    );

/// Nombre del encargado dueño de un UID (para mostrar en el historial).
final cardNameProvider = Provider.family<String?, String>((ref, uid) {
  final cards = ref.watch(rfidCardsProvider).value ?? const [];
  return cards.where((c) => c.uid == uid).firstOrNull?.name;
});
