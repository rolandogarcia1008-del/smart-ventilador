# Verificación Tuya — Ventilador v2 (TuyaLink / MQTT)

Sketch: `ventilador_v2_tuya.ino` (690 líneas, 2026-12-06). Sinric Pro queda
abandonado; el sketch de Sinric (`ventilador_v2_alexa.ino`) queda intacto.

## Qué significa que funcionó

1. Monitor Serie (115200): `Tuya conectado`
2. En iot.tuya.com, en el dispositivo registrado: estado en línea.
3. Desde Smart Life / Alexa, al encender/apagar se mueve el GPIO 18
   (relé en LOW) y el Monitor muestra `Tuya set: ...` y
   `Tuya -> Ventilador: ENCENDER / APAGAR`.

## La decisión que no se puede corregir después: el centro de datos

El sketch tiene fijo el broker de Oeste de América:

- Host: `m1.tuyaus.com`, puerto `8883`, keep-alive 60 s
- Usuario MQTT: `DeviceID|signMethod=hmacSha256,timestamp=<10 dígitos>,secureMode=1,accessType=1`
- ClientID MQTT: `tuyalink_<DeviceID>` — **no el DeviceID solo**.
- Clave: HMAC-SHA256 del `DeviceSecret` (así lo hace el sketch, verificado
  contra el protocolo MQTT estándar de Tuya).

**Corrección 2026-12-06 19:52 UTC:** el sketch usaba el DeviceID solo como
ClientID en `tuyaClient.connect(...)` y el broker lo rechazaba con
`estado=5` (no autorizado) aunque el secreto ya estuviera corregido
(último carácter `l` minúscula, no `I`). La documentación oficial del
protocolo MQTT de Tuya exige `mqttClientId = tuyalink_${deviceId}`.
Corregido en `conectarTuya()`; falta subir el sketch y confirmar
`Tuya conectado` en el Monitor Serie. Esto también explica que la
licencia en Oeste de América siga en Used 0: el dispositivo nunca llegó
a conectar, así que Used 0 por sí solo no prueba que el registro quedara
en China; la comprobación del desplegable de China sigue pendiente como
segundo descarte si el error persiste tras esta corrección.

Según la documentación de Tuya, una licencia asignada a un centro de
datos **no se puede transferir a otro**. Por eso, al pedir la licencia
gratuita y registrar el dispositivo, el centro de datos debe ser
**Western America / Oeste de América**. Si se registra en otro centro
(por ejemplo, Central Europe o China), el ESP32 no conectará a
`m1.tuyaus.com` aunque las 3 claves estén bien pegadas.

## Lectura del Monitor Serie si no conecta

- `Tuya: esperando hora NTP` → el ESP32 no tiene hora sincronizada.
  La firma MQTT usa la hora actual, así que sin STA con internet (red
  de casa) Tuya no llega. La app por AP (`192.168.4.1`) sigue igual.
- `Tuya: fallo MQTT, estado=N` → es el código de PubSubClient:
  `-4` timeout de conexión, `-2` fallo al conectar, `5` no autorizado
  (credenciales / licencia / centro de datos), `4` credenciales
  incorrectas, `2` DeviceID rechazado. Un `5` con las claves bien
  pegadas apunta primero al centro de datos o a la licencia, no al
  código.
- Si no sale nada de Tuya: revisar que haya red guardada en STA y que
  el sketch subido sea este (no el de Sinric).

## Paso más incierto: Smart Life

El paso "agregar el dispositivo en Smart Life" es el menos preciso de
la puesta en marcha: el ESP32 no tiene modo de emparejamiento
Wi-Fi/Bluetooth, así que el "Agregar dispositivo" normal no lo va a
descubrir como un enchufe comercial. La documentación de Tuya indica
que los dispositivos TuyaLink se agregan en la app escaneando un
código QR. Esto está **sin confirmar para este producto concreto**:
si Smart Life no lo muestra tras conectar, no reinstalar el sketch;
primero revisar en iot.tuya.com si el dispositivo está en línea y
buscar la opción de escanear QR en la app.

## Qué quedó desactualizado con el cambio a Tuya

- La guía completa desde cero de 32 páginas (2026-12-05) y el manual
  detallado Alexa–ESP32 con Sinric Pro de 14 páginas describen el
  camino Sinric Pro. Si esa guía se entrega a otra persona tal cual,
  construirá la versión Sinric, no la Tuya. Pendiente decidir si se
  actualiza la guía a Tuya (reemplazar solo la parte de Alexa/Sinric
  por producto TuyaLink + Smart Life + skill Tuya Smart).

## Datos que no van en ningún documento

ProductID, DeviceID y DeviceSecret son privados. En el sketch van
solo como `TU-PRODUCT-ID`, `TU-DEVICE-ID` y `TU-DEVICE-SECRET`.
