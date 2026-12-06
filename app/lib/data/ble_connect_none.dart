import 'ble_link.dart';
import 'models.dart';

/// En esta plataforma (navegador) no hay Bluetooth LE.
Future<bool> bleAvailable() async => false;

Future<BleLink> connectBle() async => throw const AppException(
  'El modo local por Bluetooth solo funciona en la app de Android.',
);
