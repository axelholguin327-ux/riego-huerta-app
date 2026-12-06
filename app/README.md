# App Huerta Manzanos (Flutter)

App móvil del sistema de riego. Se conecta a **ThingsBoard Cloud** y controla el nodo físico `nodo-huerta-test`:

- **Telemetría en vivo** por WebSocket: humedad de suelo, temperatura, válvulas, bomba y modo.
- **Riego** con el RPC `setIrrigation`, **modo** automático o manual y **umbral** de humedad (los dos como atributos compartidos).
- **Alarmas** del Rule Engine, que se pueden reconocer.
- **Historial**: gráfica de humedad y eventos de riego.
- **Contador de riego**: debajo de la duración se ve cuánto le queda al riego. Sigue contando aunque se caiga la red; el ESP32 cierra la válvula a tiempo y, al reconectar, la telemetría lo confirma.
- **Dos formas de control** (firmware 0.6):

  | | Remoto (internet) | Local (Bluetooth) |
  |---|---|---|
  | Canal | ThingsBoard (REST + WebSocket) | BLE directo al ESP32 (`RiegoHuerta`) |
  | Internet | Sí | No hace falta |
  | Ver sensores | Sí | Sí, sin tarjeta |
  | Regar / modo / umbral | Sí, **sin RFID** (basta el login) | Sí, **solo con tarjeta RFID** pasada en el lector |

  El modo local se abre con **"Modo local (Bluetooth, sin internet)"** en el login, o tocando el aviso "Sin conexión a Internet" del Panel. Solo funciona en la app de Android (los navegadores del iPhone no tienen Bluetooth). La sesión de la tarjeta dura 5 min, se renueva con cada comando y se cierra al desconectar el Bluetooth.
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
flutter test                      # 22 pruebas automáticas (incluye un ESP32 simulado por Bluetooth)
dart run flutter_launcher_icons   # regenera el ícono (assets/icon)
```

Para iniciar sesión se usa un **usuario de cliente de ThingsBoard** que tenga asignado `nodo-huerta-test`; los pasos están en [`../firmware/README.md`](../firmware/README.md). Sin ese usuario, entra con **"Entrar en modo demo"**.

## Lista de verificación con el nodo físico

1. **ThingsBoard**: el usuario de cliente existe y `nodo-huerta-test` está asignado a su cliente.
2. **Firmware 0.6** (`sketch_riego_fisico_v3_ble.ino`, partición *Huge APP*). En el monitor serie aparecen `MQTT OK` y `[BLE] Anunciando como 'RiegoHuerta'`.
3. **Login** con el usuario de cliente. El header debe decir `● nodo-huerta-test · En línea` y "Actualizado hace X s" debe avanzar cada 10 s.
4. **Riego → Regar Zona 1 (30 s)**: se escucha el relé, se enciende la bomba y el chip cambia a "Regando". A los 30 s se apaga solo.
5. **Detener** mientras riega: la válvula se cierra de inmediato.
6. **Modo manual / automático**: el chip del panel cambia. Reinicia el ESP32 y confirma que conserva el modo.
7. **Umbral**: muévelo a 60 %. En modo automático, la zona con humedad menor a 60 debe empezar a regar.
8. **Modo local**: activa el modo avión y luego vuelve a encender solo el Bluetooth. Entra con *Modo local (Bluetooth)*. Se ven los sensores y Riego dice "Pasa tu tarjeta por el lector". Pasa la tarjeta autorizada (pitido largo): aparece "Control local habilitado" con la cuenta regresiva de la sesión y ya se puede regar. Con la tarjeta no autorizada sale "Tarjeta no autorizada" (3 pitidos).
9. **Alarma**: saca un sensor de la tierra (humedad < 25 %). En 30 s debe aparecer en Alarmas, con notificación. Reconócela.
10. **Sin señal**: activa el modo avión. La app muestra "Sin conexión a Internet" con los últimos datos y desactiva los botones de riego.

## Web app y modo visitante (feria de ciencias)

La versión web está publicada en GitHub Pages y funciona en cualquier celular (iPhone incluido) desde el navegador:

- App: https://axelholguin327-ux.github.io/riego-huerta-app/webapp/
- Enlace del QR (entra directo como visitante): https://axelholguin327-ux.github.io/riego-huerta-app/webapp/?visitante
- Cartel para imprimir: [`../docs/feria/cartel_qr.pdf`](../docs/feria/cartel_qr.pdf)

En iPhone se puede agregar a la pantalla de inicio desde Safari → Compartir → **Agregar a inicio**, y se abre como app.

**Qué puede hacer un visitante:** ver el panel, el historial y las alarmas, y regar una zona **10 s**, con una espera de 20 s entre riegos. No puede cambiar el modo, el umbral ni las tarjetas, ni reconocer alarmas.

### 1. Usuario visitante con permisos mínimos (ThingsBoard)

Sus datos quedan dentro de la página pública, así que **solo debe poder ver y regar**:

1. **Customers & users → Roles → +**: nombre `Visitante feria`, tipo **Generic**. Permisos:
   - *Device*: Read, Read attributes, Read telemetry, **RPC call**
   - *Alarm*: Read
   - *Customer*: Read (sin este, el login da "no tiene permiso", porque la app lista los dispositivos del cliente)
2. **Customers → Huerta Manzanos → User groups → +**: crea el grupo `Visitantes` y asígnale el rol `Visitante feria`.
3. **Users → +**: crea un usuario (por ejemplo `feria.huerta@...`) con Owner = *Huerta Manzanos*, Group = `Visitantes`. Actívalo y define su contraseña.

### 2. Publicar la web con el visitante

```powershell
cd C:\dev\riego-huerta-app\app
powershell -ExecutionPolicy Bypass -File publicar_web.ps1
```

El script pide el correo y la contraseña del visitante, compila la web, la copia a `../webapp` y la sube a GitHub. En 1 o 2 minutos el botón **"Entrar como visitante"** aparece en la web y el QR entra directo.

### 3. Al terminar la feria

En ThingsBoard → **Users** → usuario visitante → **Disable account**. Con eso el acceso público queda cerrado aunque alguien guarde el enlace.
