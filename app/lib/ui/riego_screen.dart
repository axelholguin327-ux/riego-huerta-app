import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config.dart';
import '../data/ble_repository.dart';
import '../data/models.dart';
import '../state/providers.dart';
import '../theme.dart';
import 'panel_screen.dart';
import 'widgets.dart';

/// Acción principal: control de riego.
/// - Remoto (internet): RPC por ThingsBoard, sin tarjeta (basta el login).
/// - Local (Bluetooth): comandos directos al ESP32, solo con tarjeta RFID.
class RiegoScreen extends ConsumerStatefulWidget {
  const RiegoScreen({super.key});
  @override
  ConsumerState<RiegoScreen> createState() => _RiegoScreenState();
}

class _RiegoScreenState extends ConsumerState<RiegoScreen> {
  int _duration = 60;
  double? _threshold; // valor mientras se arrastra el slider
  final _busyZone = <int>{};
  bool _busyMode = false;
  // Visitantes: espera entre riegos para que no se acumulen comandos.
  int _cooldownLeft = 0; // segundos que faltan para volver a regar
  Timer? _cooldownTimer;

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    super.dispose();
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldownLeft = AppConfig.visitorCooldown.inSeconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldownLeft--);
      if (_cooldownLeft <= 0) t.cancel();
    });
  }

  /// Ejecuta un comando y muestra el resultado. Regresa true si funcionó.
  Future<bool> _run(
    Future<void> Function() action, {
    required String ok,
    IconData icon = Icons.check_circle_rounded,
  }) async {
    try {
      await action();
      if (mounted) toast(context, ok, icon: icon);
      return true;
    } catch (e) {
      if (mounted) toast(context, '$e', icon: Icons.error_rounded, error: true);
      return false;
    }
  }

  Future<void> _irrigate(int zone) async {
    final visitor = ref.read(isVisitorProvider);
    final dur = visitor ? AppConfig.visitorIrrigationS : _duration;
    final yes = await confirm(
      context,
      title: '¿Regar Zona $zone?',
      text:
          'Se abrirá la electroválvula de la zona $zone y se encenderá la bomba durante $dur s.',
      icon: Icons.water_drop_rounded,
      ok: 'Regar',
    );
    if (!yes) return;
    setState(() => _busyZone.add(zone));
    final done = await _run(
      () => ref.read(repoProvider).setIrrigation(zone, true, dur),
      ok: 'Zona $zone: riego iniciado por $dur s',
      icon: Icons.water_drop_rounded,
    );
    if (done) ref.read(irrigationTimersProvider.notifier).start(zone, dur);
    if (visitor) _startCooldown();
    if (mounted) setState(() => _busyZone.remove(zone));
  }

  Future<void> _stop(int zone) async {
    setState(() => _busyZone.add(zone));
    final done = await _run(
      () => ref.read(repoProvider).setIrrigation(zone, false, 1),
      ok: 'Zona $zone: riego detenido',
      icon: Icons.stop_circle_rounded,
    );
    if (done) ref.read(irrigationTimersProvider.notifier).stop(zone);
    if (mounted) setState(() => _busyZone.remove(zone));
  }

  Future<void> _setMode(String mode) async {
    final label = mode == 'auto' ? 'automático' : 'manual';
    setState(() => _busyMode = true);
    try {
      final confirmed = await ref.read(repoProvider).setMode(mode);
      if (mounted) {
        toast(
          context,
          confirmed
              ? 'Modo cambiado a $label'
              : 'Modo guardado como $label; se aplicará cuando el nodo se conecte',
          icon: Icons.sync_alt_rounded,
        );
      }
    } catch (e) {
      if (mounted) toast(context, '$e', icon: Icons.error_rounded, error: true);
    }
    if (mounted) setState(() => _busyMode = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(telemetryProvider).value ?? Telemetry.empty;
    final online = ref.watch(nodeOnlineProvider);
    final visitor = ref.watch(isVisitorProvider);
    final local = ref.watch(isLocalProvider);
    // En modo local los comandos solo se aceptan con tarjeta RFID.
    final authorized =
        !local || (ref.watch(localStatusProvider).value?.authorized ?? false);
    final th = _threshold ?? t.threshold.toDouble();
    final wait = _cooldownLeft;
    final canSettings = authorized && (!local || online);
    final canIrrigate = online && authorized && wait == 0;

    return Scaffold(
      appBar: header(
        'Control de riego',
        visitor
            ? 'Modo visitante · feria de ciencias'
            : local
            ? 'Por Bluetooth · los comandos piden tarjeta RFID'
            : 'Comandos enviados al ESP32 por internet',
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpace.s4),
        children: [
          const OfflineBanner(),
          const LocalAccessCard(),
          if (visitor) ...[
            InfoBanner(
              icon: Icons.emoji_people_rounded,
              kind: ChipKind.info,
              title: 'Modo visitante',
              text: wait > 0
                  ? 'Espera $wait s para volver a regar.'
                  : 'Riega una zona durante ${AppConfig.visitorIrrigationS} s y mira cómo cambia la humedad en el Panel.',
            ),
            const SizedBox(height: AppSpace.s3),
          ],
          if (!visitor) ...[
            SectionCard(
              title: 'Modo de operación',
              trailing: _busyMode
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: 'auto',
                      label: Text('Automático'),
                      icon: Icon(Icons.autorenew_rounded),
                    ),
                    ButtonSegment(
                      value: 'manual',
                      label: Text('Manual'),
                      icon: Icon(Icons.touch_app_rounded),
                    ),
                  ],
                  selected: {t.mode},
                  onSelectionChanged: _busyMode || !canSettings
                      ? null
                      : (s) => _setMode(s.first),
                ),
              ),
            ),
            const SizedBox(height: AppSpace.s3),
            SectionCard(
              title: 'Umbral de riego',
              trailing: Text(
                '${th.round()} %',
                style: const TextStyle(
                  color: AppColors.verde,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Column(
                children: [
                  Slider(
                    min: 10,
                    max: 90,
                    divisions: 80,
                    value: th.clamp(10, 90),
                    label: '${th.round()} %',
                    onChanged: canSettings
                        ? (v) => setState(() => _threshold = v)
                        : null,
                    onChangeEnd: (v) async {
                      await _run(
                        () => ref.read(repoProvider).setThreshold(v.round()),
                        ok: 'Umbral actualizado a ${v.round()} %',
                        icon: Icons.tune_rounded,
                      );
                      if (mounted) setState(() => _threshold = null);
                    },
                  ),
                  const Text(
                    'En modo automático la zona se riega cuando su humedad baja de este valor',
                    style: TextStyle(fontSize: 12, color: AppColors.texto2),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.s3),
            SectionCard(
              title: 'Duración del riego manual',
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: 30, label: Text('30 s')),
                  ButtonSegment(value: 60, label: Text('60 s')),
                  ButtonSegment(value: 120, label: Text('120 s')),
                  ButtonSegment(value: 300, label: Text('5 min')),
                ],
                selected: {_duration},
                onSelectionChanged: (s) => setState(() => _duration = s.first),
              ),
            ),
          ],
          const IrrigationCountdown(),
          for (final zone in [1, 2]) ...[
            const SizedBox(height: AppSpace.s3),
            SectionCard(
              title: 'Zona $zone · ${t.soil(zone) ?? '--'} %',
              trailing: _busyZone.contains(zone)
                  ? const StatusChip(
                      'Enviando…',
                      kind: ChipKind.info,
                      icon: Icons.send_rounded,
                    )
                  : t.valve(zone)
                  ? const StatusChip('Regando', kind: ChipKind.ok)
                  : const StatusChip('Válvula cerrada'),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: canIrrigate && !_busyZone.contains(zone)
                          ? () => _irrigate(zone)
                          : null,
                      child: Text(wait > 0 ? 'Espera $wait s' : 'Regar'),
                    ),
                  ),
                  const SizedBox(width: AppSpace.s2),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.rojo,
                        side: const BorderSide(
                          color: AppColors.rojo,
                          width: 1.5,
                        ),
                      ),
                      onPressed:
                          online && authorized && !_busyZone.contains(zone)
                          ? () => _stop(zone)
                          : null,
                      child: const Text('Detener'),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpace.s3),
          Text(
            'Bomba ${t.pump ? 'encendida' : 'apagada'} · se enciende sola cuando alguna válvula está abierta',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: AppColors.texto2),
          ),
        ],
      ),
    );
  }
}

String _mmss(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Cuenta regresiva del riego en curso (debajo de la duración).
///
/// La cuenta la lleva el teléfono desde que el nodo aceptó el comando, así
/// que sigue avanzando aunque se pierda la conexión; el ESP32 cierra la
/// válvula a tiempo por su cuenta y al reconectar la telemetría lo confirma.
class IrrigationCountdown extends ConsumerStatefulWidget {
  const IrrigationCountdown({super.key});
  @override
  ConsumerState<IrrigationCountdown> createState() =>
      _IrrigationCountdownState();
}

class _IrrigationCountdownState extends ConsumerState<IrrigationCountdown> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timers = ref.watch(irrigationTimersProvider);
    final t = ref.watch(telemetryProvider).value ?? Telemetry.empty;
    final online = ref.watch(nodeOnlineProvider);
    final now = DateTime.now();
    final rows = <Widget>[];
    final finished = <int>[];

    for (final zone in [1, 2]) {
      final timer = timers[zone];
      final open = t.valve(zone);
      if (timer != null) {
        final elapsed = now.difference(timer.start);
        final left = timer.end.difference(now);
        // Terminó: el nodo ya reportó la válvula cerrada (o pasó mucho tiempo).
        if ((!open && elapsed.inSeconds > 15 && online) ||
            now.isAfter(timer.end.add(const Duration(minutes: 3)))) {
          finished.add(zone);
          continue;
        }
        final ms = timer.total.inMilliseconds;
        rows.add(
          _CountdownRow(
            zone: zone,
            title: left.isNegative
                ? 'Tiempo cumplido'
                : 'Quedan ${_mmss(left)} de ${_mmss(timer.total)}',
            subtitle: left.isNegative
                ? online
                      ? 'Esperando que el nodo confirme el cierre de la válvula…'
                      : 'El ESP32 cierra la válvula por su cuenta; se confirmará al recuperar la conexión.'
                : 'Inició a las ${TimeOfDay.fromDateTime(timer.start).format(context)}',
            progress: ms == 0 ? 1 : elapsed.inMilliseconds / ms,
          ),
        );
      } else if (open) {
        rows.add(
          _CountdownRow(
            zone: zone,
            title: t.mode == 'auto'
                ? 'Riego automático en curso'
                : 'Regando (iniciado fuera de esta app)',
            subtitle: 'El nodo lo apaga solo al llegar a la humedad o al tiempo límite.',
          ),
        );
      }
    }
    if (finished.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final z in finished) {
          ref.read(irrigationTimersProvider.notifier).stop(z);
        }
      });
    }
    if (rows.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s3),
      child: SectionCard(
        title: 'Riego en curso',
        trailing: online
            ? null
            : const StatusChip(
                'Sin conexión',
                kind: ChipKind.error,
                icon: Icons.cloud_off_rounded,
              ),
        child: Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const Divider(height: AppSpace.s4),
              rows[i],
            ],
            if (!online) ...[
              const SizedBox(height: AppSpace.s2),
              const Text(
                'El contador sigue en el teléfono aunque no haya red.',
                style: TextStyle(fontSize: 12, color: AppColors.texto2),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CountdownRow extends StatelessWidget {
  final int zone;
  final String title;
  final String subtitle;
  final double? progress; // null = sin tiempo conocido
  const _CountdownRow({
    required this.zone,
    required this.title,
    required this.subtitle,
    this.progress,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Icon(Icons.timer_outlined, size: 18, color: AppColors.azul),
          const SizedBox(width: 6),
          Text(
            'Zona $zone',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: AppSpace.s2),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.azul,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpace.s2),
      ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: LinearProgressIndicator(
          value: progress?.clamp(0, 1),
          minHeight: 8,
          color: AppColors.azul,
          backgroundColor: AppColors.borde,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        subtitle,
        style: const TextStyle(fontSize: 12, color: AppColors.texto2),
      ),
    ],
  );
}

/// Modo local: estado del Bluetooth y de la tarjeta RFID.
class LocalAccessCard extends ConsumerStatefulWidget {
  const LocalAccessCard({super.key});
  @override
  ConsumerState<LocalAccessCard> createState() => _LocalAccessCardState();
}

class _LocalAccessCardState extends ConsumerState<LocalAccessCard> {
  late final Timer _tick;
  bool _reconnecting = false;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted &&
          (ref.read(localStatusProvider).value?.authorized ?? false)) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  Future<void> _reconnect() async {
    final repo = ref.read(repoProvider);
    if (repo is! BleRepository || _reconnecting) return;
    setState(() => _reconnecting = true);
    try {
      await repo.reconnect();
      if (mounted) toast(context, 'Conectado de nuevo por Bluetooth');
    } catch (e) {
      if (mounted) toast(context, '$e', icon: Icons.error_rounded, error: true);
    }
    if (mounted) setState(() => _reconnecting = false);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(localStatusProvider).value;
    if (st == null) return const SizedBox.shrink();
    final Widget banner;
    if (!st.connected) {
      banner = InfoBanner(
        icon: Icons.bluetooth_disabled_rounded,
        kind: ChipKind.error,
        title: _reconnecting ? 'Reconectando…' : 'Bluetooth desconectado',
        text: 'Se cerró la sesión de la tarjeta. Acércate al nodo y toca aquí para reconectar.',
        onTap: _reconnect,
      );
    } else if (!st.authorized) {
      banner = const InfoBanner(
        icon: Icons.contactless_rounded,
        title: 'Pasa tu tarjeta por el lector',
        text: 'Conectado por Bluetooth. Puedes ver los sensores; para regar o cambiar ajustes pasa una tarjeta RFID autorizada.',
      );
    } else {
      final left = Duration(seconds: st.secondsLeft(DateTime.now()));
      banner = InfoBanner(
        icon: Icons.lock_open_rounded,
        kind: ChipKind.info,
        title: 'Control local habilitado',
        text:
            '${st.cardUid == null ? 'Tarjeta autorizada' : 'Tarjeta ${st.cardUid}'} · '
            'la sesión se cierra en ${_mmss(left)} (se renueva con cada comando).',
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.s3),
      child: banner,
    );
  }
}
