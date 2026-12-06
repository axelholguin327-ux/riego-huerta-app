// Enlace Bluetooth LE con el ESP32 (servicio tipo "UART" de Nordic).
// Ver docs/Protocolo_BLE_App_Riego (firmware 0.6).
import 'dart:convert';

/// Datos del servicio que anuncia el firmware.
abstract final class BleProtocol {
  static const deviceName = 'RiegoHuerta';
  static const service = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
  static const rx = '6e400002-b5a3-f393-e0a9-e50e24dcca9e'; // app -> ESP32
  static const tx = '6e400003-b5a3-f393-e0a9-e50e24dcca9e'; // ESP32 -> app
}

/// Conexión abierta con el nodo: mensajes JSON de una línea.
abstract class BleLink {
  /// Líneas completas recibidas del ESP32 (sin el '\n').
  Stream<String> get lines;

  /// Emite false cuando se pierde la conexión.
  Stream<bool> get connection;

  /// Manda una línea JSON (el '\n' final lo agrega el enlace).
  Future<void> send(String line);

  Future<void> close();
}

/// Junta los trozos de 20 bytes que manda el ESP32 hasta encontrar '\n'.
class BleLineBuffer {
  final _bytes = <int>[];

  /// Agrega bytes y regresa las líneas que quedaron completas.
  List<String> add(List<int> chunk) {
    final out = <String>[];
    for (final b in chunk) {
      if (b == 10) {
        final line = utf8.decode(_bytes, allowMalformed: true).trim();
        _bytes.clear();
        if (line.isNotEmpty) out.add(line);
      } else if (b != 13 && _bytes.length < 2048) {
        _bytes.add(b);
      }
    }
    return out;
  }
}
