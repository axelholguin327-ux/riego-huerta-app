# App Huerta Manzanos (Flutter)

App móvil del sistema de riego. Se conecta a **ThingsBoard Cloud** y controla el nodo físico `nodo-huerta-test`:

- **Telemetría en vivo** por WebSocket: humedad de suelo, temperatura, válvulas, bomba y modo.
- **Riego** con el RPC `setIrrigation`, **modo** automático o manual y **umbral** de humedad (los dos como atributos compartidos).
- **Alarmas** del Rule Engine, que se pueden reconocer.
- **Historial**: gráfica de humedad, eventos de riego y accesos RFID.
- **Tarjetas RFID**: se registran desde la app y se guardan en el atributo compartido `rfid_cards`. Las lee el firmware 0.4.
- **Sin señal en campo**: guarda en el teléfono (sqflite) los últimos datos, las alarmas y las tarjetas, y no cierra la sesión si no hay Internet.
- **Notificaciones** cuando aparece una alarma nueva (la app revisa cada 30 s mientras está abierta).
- **Modo demo**: simula el nodo para probar o presentar sin hardware.

## Estructura (arquitectura por capas)

```
lib/
├─ config.dart              Servidor y nombre del dispositivo (sin contraseñas)
├─ theme.dart               Tokens de la guía de estilo
├─ router.dart              Navegación (go_router) y barra inferior
├─ data/                    Capa de datos
│  ├─ models.dart
│  ├─ repository.dart       Interfaz
│  ├─ thingsboard_repository.dart   REST + WebSocket de ThingsBoard
│  ├─ local_cache.dart      Caché local (sqflite)
│  └─ demo_repository.dart  Simulación del nodo
├─ services/notifications.dart      Notificaciones de alarmas
├─ state/providers.dart     Lógica y estado (Riverpod)
└─ ui/                      Pantallas
```

## Ejecutar

El proyecto se trabaja en `C:\dev\riego-huerta-app`, fuera de OneDrive. Ahí la ruta es corta y OneDrive no intenta sincronizar la carpeta `build`.

```powershell
cd C:\dev\riego-huerta-app\app
flutter run -d windows            # en la PC
flutter run                       # en un Android conectado por USB
flutter build apk --release       # genera build\app\outputs\flutter-apk\app-release.apk
flutter test                      # 14 pruebas automáticas
dart run flutter_launcher_icons   # regenera el ícono (assets/icon)
```

Para iniciar sesión se usa un **usuario de cliente de ThingsBoard** que tenga asignado `nodo-huerta-test`; los pasos están en [`../firmware/README.md`](../firmware/README.md). Sin ese usuario, entra con **"Entrar en modo demo"**.

## Lista de verificación con el nodo físico

1. **ThingsBoard**: el usuario de cliente existe y `nodo-huerta-test` está asignado a su cliente.
2. **Firmware 0.4** cargado. En el monitor serie aparecen `fw 0.4`, `MQTT OK` y `Tarjetas RFID cargadas`.
3. **Login** con el usuario de cliente. El header debe decir `● nodo-huerta-test · En línea` y "Actualizado hace X s" debe avanzar cada 10 s.
4. **Riego → Regar Zona 1 (30 s)**: se escucha el relé, se enciende la bomba y el chip cambia a "Regando". A los 30 s se apaga solo.
5. **Detener** mientras riega: la válvula se cierra de inmediato.
6. **Modo manual / automático**: el chip del panel cambia. Reinicia el ESP32 y confirma que conserva el modo.
7. **Umbral**: muévelo a 60 %. En modo automático, la zona con humedad menor a 60 debe empezar a regar.
8. **Tarjetas**: Más → Tarjetas RFID → Registrar → *Leer tarjeta en el nodo* → acerca la tarjeta → Guardar. Al pasarla otra vez, debe regar su zona y aparecer en Historial como acceso válido.
9. **Alarma**: saca un sensor de la tierra (humedad < 25 %). En 30 s debe aparecer en Alarmas, con notificación. Reconócela.
10. **Sin señal**: activa el modo avión. La app muestra "Sin conexión a Internet" con los últimos datos y desactiva los botones de riego.
