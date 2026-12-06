import 'models.dart';

/// Operaciones que la app necesita del sistema de riego.
///
/// La UI y los controladores solo conocen esta interfaz; hay tres
/// implementaciones: [ThingsBoardRepository] (remoto, por internet),
/// [BleRepository] (local, por Bluetooth) y [DemoRepository] (datos
/// simulados para presentar o probar sin el nodo).
abstract class HuertaRepository {
  String get userName;
  String get userEmail;
  bool get isDemo;

  /// Sesión de visitante (feria): solo puede ver y hacer riegos cortos.
  bool get isVisitor;

  /// Modo local: conexión directa al ESP32 por Bluetooth, sin internet.
  /// Los comandos solo se aceptan con una tarjeta RFID pasada en el lector.
  bool get isLocal;

  Future<DeviceInfo> device();

  /// true mientras la app logra comunicarse con el nodo (por ThingsBoard o
  /// por Bluetooth). Cuando es false, se muestran los últimos datos.
  Stream<bool> serverReachable();

  /// Telemetría en vivo. Emite el estado completo cada vez que llega un dato.
  Stream<Telemetry> telemetry();

  /// RPC `setIrrigation` al ESP32.
  Future<void> setIrrigation(int zone, bool state, int durationS);

  /// Cambia el modo (atributo compartido `mode` + RPC `setMode`).
  /// Regresa false si el nodo no respondió (el cambio se aplica al reconectar).
  Future<bool> setMode(String mode);

  /// Umbral de humedad (atributo compartido `soil_threshold_pct`).
  Future<void> setThreshold(int pct);

  Future<List<AlarmItem>> alarms();
  Future<void> ackAlarm(String id);

  Future<List<SoilPoint>> soilHistory(Duration range);
  Future<List<IrrigationEvent>> irrigationEvents(Duration range);

  /// Lecturas de tarjeta RFID. Desde el firmware 0.6 el RFID solo se usa en
  /// el modo local (Bluetooth); en remoto la autenticación es el login.
  Future<List<RfidAccess>> rfidAccesses({int limit = 20});

  Future<void> close();
}
