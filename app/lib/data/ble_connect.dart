// Elige la implementación de Bluetooth según la plataforma: en el navegador
// no existe dart:io ni flutter_blue_plus, así que se usa una que avisa que
// el modo local no está disponible.
export 'ble_connect_none.dart' if (dart.library.io) 'ble_connect_fbp.dart';
