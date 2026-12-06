// Bluetooth LE real con flutter_blue_plus (Android; también iOS).
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_link.dart';
import 'models.dart';

/// true si este teléfono puede usar el modo local.
Future<bool> bleAvailable() async {
  if (!(Platform.isAndroid || Platform.isIOS)) return false;
  try {
    return await FlutterBluePlus.isSupported;
  } catch (_) {
    return false;
  }
}

/// Busca el nodo "RiegoHuerta", se conecta y se suscribe a sus mensajes.
Future<BleLink> connectBle() async {
  if (!await bleAvailable()) {
    throw const AppException('Este teléfono no tiene Bluetooth LE.');
  }
  await _ensureAdapterOn();

  final svc = Guid(BleProtocol.service);
  final device = await _scan(svc);

  try {
    // Proyecto escolar: licencia "nonprofit" de flutter_blue_plus
    // (uso personal / instituciones educativas).
    await device.connect(
      license: License.nonprofit,
      timeout: const Duration(seconds: 15),
    );
  } catch (_) {
    throw const AppException(
      'No se pudo conectar con el nodo por Bluetooth. Intenta de nuevo.',
      network: true,
    );
  }

  try {
    final services = await device.discoverServices();
    final s = services.where((x) => x.uuid == svc).firstOrNull;
    final rx = s?.characteristics
        .where((c) => c.uuid == Guid(BleProtocol.rx))
        .firstOrNull;
    final tx = s?.characteristics
        .where((c) => c.uuid == Guid(BleProtocol.tx))
        .firstOrNull;
    if (rx == null || tx == null) {
      throw const AppException(
        'El dispositivo encontrado no es el nodo de riego (firmware 0.6).',
      );
    }
    final link = _FbpLink(device, rx, tx);
    await link._start();
    return link;
  } catch (e) {
    try {
      await device.disconnect();
    } catch (_) {}
    if (e is AppException) rethrow;
    throw const AppException(
      'Se conectó con el nodo pero no respondió. Intenta de nuevo.',
      network: true,
    );
  }
}

Future<void> _ensureAdapterOn() async {
  final state = await FlutterBluePlus.adapterState
      .where((s) => s != BluetoothAdapterState.unknown)
      .first
      .timeout(
        const Duration(seconds: 3),
        onTimeout: () => BluetoothAdapterState.unknown,
      );
  if (state == BluetoothAdapterState.on) return;
  if (state == BluetoothAdapterState.unauthorized) {
    throw const AppException(
      'Da permiso de "Dispositivos cercanos" (Bluetooth) a la app en Ajustes.',
    );
  }
  if (Platform.isAndroid) {
    try {
      await FlutterBluePlus.turnOn(); // Android muestra "¿Activar Bluetooth?"
    } catch (_) {}
  }
  try {
    await FlutterBluePlus.adapterState
        .firstWhere((s) => s == BluetoothAdapterState.on)
        .timeout(const Duration(seconds: 10));
  } on TimeoutException {
    throw const AppException('Enciende el Bluetooth del teléfono.');
  }
}

Future<BluetoothDevice> _scan(Guid svc) async {
  final found = Completer<BluetoothDevice>();
  final sub = FlutterBluePlus.onScanResults.listen((results) {
    for (final r in results) {
      final ad = r.advertisementData;
      final match =
          ad.advName == BleProtocol.deviceName ||
          r.device.platformName == BleProtocol.deviceName ||
          ad.serviceUuids.contains(svc);
      if (match && !found.isCompleted) found.complete(r.device);
    }
  }, onError: (_) {});
  try {
    await FlutterBluePlus.startScan(timeout: const Duration(seconds: 12));
    return await found.future.timeout(const Duration(seconds: 12));
  } on TimeoutException {
    throw const AppException(
      'No se encontró el nodo "RiegoHuerta". Acércate al sistema y revisa '
      'que el ESP32 esté encendido y que nadie más esté conectado.',
      network: true,
    );
  } on AppException {
    rethrow;
  } catch (_) {
    throw const AppException(
      'No se pudo buscar por Bluetooth. Revisa que la app tenga permiso de '
      '"Dispositivos cercanos" y que el Bluetooth esté encendido.',
    );
  } finally {
    await sub.cancel();
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }
}

class _FbpLink implements BleLink {
  _FbpLink(this._device, this._rx, this._tx);
  final BluetoothDevice _device;
  final BluetoothCharacteristic _rx, _tx;
  final _buffer = BleLineBuffer();
  final _lines = StreamController<String>.broadcast();
  final _conn = StreamController<bool>.broadcast();
  final _subs = <StreamSubscription<dynamic>>[];

  Future<void> _start() async {
    _subs.add(
      _tx.onValueReceived.listen((bytes) {
        for (final l in _buffer.add(bytes)) {
          _lines.add(l);
        }
      }),
    );
    _subs.add(
      _device.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected) _conn.add(false);
      }),
    );
    await _tx.setNotifyValue(true);
  }

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Stream<bool> get connection => _conn.stream;

  @override
  Future<void> send(String line) async {
    final bytes = utf8.encode('$line\n');
    // Trozos del tamaño del MTU negociado (mínimo 20 bytes).
    final size = max(20, _device.mtuNow - 3);
    for (var i = 0; i < bytes.length; i += size) {
      await _rx.write(bytes.sublist(i, min(i + size, bytes.length)));
    }
  }

  @override
  Future<void> close() async {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    try {
      await _device.disconnect();
    } catch (_) {}
  }
}
