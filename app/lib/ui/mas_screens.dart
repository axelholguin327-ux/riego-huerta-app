import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config.dart';
import '../state/providers.dart';
import '../theme.dart';
import 'widgets.dart';

// ------------------------------------------------------------------ Más ---

class MasScreen extends ConsumerWidget {
  const MasScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(repoProvider);
    final initials = repo.userName
        .trim()
        .split(RegExp(r'\s+'))
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    return Scaffold(
      appBar: header('Más opciones', 'Cuenta y configuración'),
      body: ListView(
        padding: const EdgeInsets.all(AppSpace.s4),
        children: [
          SectionCard(
            child: Row(
              children: [
                CircleAvatar(
                  radius: 26,
                  backgroundColor: AppColors.verdeClaro,
                  child: Text(
                    initials,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.verde,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        repo.userName,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        repo.userEmail,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.texto2,
                        ),
                      ),
                    ],
                  ),
                ),
                if (repo.isLocal)
                  const StatusChip(
                    'Bluetooth',
                    kind: ChipKind.info,
                    icon: Icons.bluetooth_rounded,
                  )
                else if (repo.isVisitor)
                  const StatusChip('Visitante', kind: ChipKind.info)
                else if (repo.isDemo)
                  const StatusChip('Demo', kind: ChipKind.info),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.s3),
          SectionCard(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
            child: DividedList(
              children: [
                ListRow(
                  leading: StatusIcon(
                    repo.isLocal
                        ? Icons.bluetooth_rounded
                        : Icons.cloud_done_rounded,
                    kind: ChipKind.ok,
                  ),
                  title: repo.isLocal
                      ? 'Control local (Bluetooth)'
                      : 'Control remoto (internet)',
                  subtitle: repo.isLocal
                      ? 'Los comandos se habilitan pasando una tarjeta RFID'
                      : 'Sin tarjeta RFID: te autenticas con tu inicio de sesión',
                ),
                ListRow(
                  leading: const StatusIcon(Icons.memory_rounded),
                  title: 'Dispositivo',
                  subtitle: repo.isLocal ? 'RiegoHuerta' : AppConfig.deviceName,
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.texto2,
                  ),
                  onTap: () => context.go('/mas/dispositivo'),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.s3),
          SectionCard(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
            child: ListRow(
              leading: const StatusIcon(
                Icons.logout_rounded,
                kind: ChipKind.error,
              ),
              title: repo.isLocal
                  ? 'Salir del modo local'
                  : repo.isVisitor
                  ? 'Salir del modo visitante'
                  : 'Cerrar sesión',
              onTap: () async {
                final yes = await confirm(
                  context,
                  title: repo.isLocal
                      ? '¿Salir del modo local?'
                      : repo.isVisitor
                      ? '¿Salir del modo visitante?'
                      : '¿Cerrar sesión?',
                  text: repo.isLocal
                      ? 'Se desconectará el Bluetooth del nodo y se cerrará la sesión de la tarjeta.'
                      : repo.isVisitor
                      ? 'Volverás a la pantalla de inicio.'
                      : 'Tendrás que volver a ingresar tu correo y contraseña.',
                  icon: Icons.logout_rounded,
                  ok: repo.isLocal ? 'Desconectar' : 'Cerrar sesión',
                  danger: true,
                );
                if (yes) await ref.read(authProvider.notifier).logout();
              },
            ),
          ),
        ],
      ),
    );
  }
}

class DispositivoScreen extends ConsumerWidget {
  const DispositivoScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dev = ref.watch(deviceProvider);
    final online = ref.watch(nodeOnlineProvider);
    final t = ref.watch(telemetryProvider).value;
    final now = ref.watch(clockProvider).value;
    return Scaffold(
      appBar: header('Dispositivo', 'Estado del nodo ESP32', back: true),
      body: ListView(
        padding: const EdgeInsets.all(AppSpace.s4),
        children: [
          SectionCard(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
            child: DividedList(
              children: [
                ListRow(
                  leading: StatusIcon(
                    online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                    kind: online ? ChipKind.ok : ChipKind.error,
                  ),
                  title: online ? 'En línea' : 'Desconectado',
                  subtitle: 'Último dato ${timeAgo(t?.updatedAt, now)}',
                ),
                ListRow(
                  leading: const StatusIcon(Icons.memory_rounded),
                  title: dev.value?.name ?? AppConfig.deviceName,
                  subtitle:
                      'ESP32 DevKit · firmware ${dev.value?.firmware ?? '…'}',
                ),
                const ListRow(
                  leading: StatusIcon(Icons.sensors_rounded),
                  title: 'Sensores',
                  subtitle: 'DHT22 · 2× YL-69 · RC522',
                ),
                const ListRow(
                  leading: StatusIcon(Icons.plumbing_rounded),
                  title: 'Actuadores',
                  subtitle: '2 electroválvulas · bomba 12 V',
                ),
                const ListRow(
                  leading: StatusIcon(Icons.cloud_rounded, kind: ChipKind.warn),
                  title: 'Plataforma',
                  subtitle: 'ThingsBoard Cloud · MQTT',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
