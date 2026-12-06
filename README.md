# Smart Ventilador

Ventilador controlado por Wi-Fi con ESP32 y app Android en Delphi FMX.
Control local en la red de casa y control por voz con Alexa vía Tuya
(Smart Life + skill Tuya Smart).

## Hardware

- Ventilador de 20 V CC alimentado por batería de 20 V, a través de
  los contactos del relé (batería+ → COM, NO → ventilador+).
- Relé de 3.3 V, control por **GPIO 18, activo en LOW**.
- LM2596 de 20 V a **5.0 V exactos** → VIN del ESP32. Nunca aplicar
  5 V al pin 3V3 del ESP32. GND común.

## Contenido

- `firmware/ventilador_v2.ino` — firmware base v2: control local por
  Wi-Fi (AP `ESP32-Ventilador` en 192.168.4.1 + red de casa en NVS),
  endpoints `/api/info`, `/api/status`, `/api/on`, `/api/off`,
  `/api/timer`, `/api/scan`, `/api/wifi`, `/api/forget`. Temperatura
  de Open-Meteo (Guadalajara), no es sensor.
- `firmware/ventilador_v2_tuya_fix/ventilador_v2_tuya_fix.ino` —
  firmware actual: base v2 + TuyaLink por MQTT TLS a
  `m1.tuyaus.com:8883` (centro de datos Oeste de América), DP
  `switch_1`. Incluye la corrección del ClientID
  (`tuyalink_<DeviceID>`).
- `firmware/ventilador_v2_alexa/ventilador_v2_alexa.ino` — variante
  anterior con Sinric Pro, abandonada. Se conserva como referencia.
- `app/` — app Android `svn2` en Delphi FMX (RAD Studio 13,
  Android 64 bits). HTTP con Indy `TIdHTTP`, fuera del hilo de UI.
- `docs/` — notas de revisión y verificación Tuya.

## Configuración (firmware Tuya)

1. En [iot.tuya.com](https://iot.tuya.com) crear el producto
   (Electrical > Switch, TuyaLink), función estándar **Switch 1**
   (`switch_1`, bool), pedir la licencia gratuita en el centro de
   datos **Oeste de América** y registrar el dispositivo.
2. En `ventilador_v2_tuya_fix.ino` poner el certificado en las líneas
   130–132: `TUYA_PRODUCT_ID`, `TUYA_DEVICE_ID` y
   `TUYA_DEVICE_SECRET` (son privados, nunca se publican).
3. Librerías Arduino: **PubSubClient** y **ArduinoJson 6.x**.
4. Subir el sketch y verificar en el Monitor Serie
   `Tuya conectado`. En el portal el dispositivo debe pasar a en línea.

## App

Abrir `app/svn2.dproj` en RAD Studio 13 y compilar para Android 64
bits. La app guarda la IP del ESP32 en `Ventilador.ini`; la
contraseña Wi-Fi nunca se guarda en la app, solo se envía al ESP32.
