#include <WiFi.h>
#include <WebServer.h>
#include <HTTPClient.h>
#include <WiFiClientSecure.h>
#include <Preferences.h>
#include <ESPmDNS.h>
#include <time.h>

// ============================================================
// VENTILADOR v2 - REBUILD COMPLETO
// ============================================================
// Idea central: el ESP32 SIEMPRE tiene su AP activo, y la red
// de casa es solo un dato que se configura desde la app.
// Asi la app funciona en CUALQUIER red Wi-Fi, no solo en una.
//
//  AP (siempre activo):
//    SSID: ESP32-Ventilador   Clave: ventilador123
//    IP:   192.168.4.1
//  STA (red de casa, guardada en NVS):
//    Se configura desde la app (uWiFi) con POST /api/wifi.
//    Si falla o no hay red guardada, el AP sigue activo.
//
//  mDNS: ventilador.local (cuando esta en STA; en Android
//  no siempre resuelve .local, por eso la app usa la IP
//  que lee de /api/info, no el nombre mDNS).
//
//  Rele: GPIO 18, activo en LOW. Ventilador 20 V por los
//  contactos del rele, como en el diagrama de la v1.0.
//  NO hay ninguna red de casa fija en este codigo.
//
// Endpoints (todos JSON):
//   GET  /api/info    estado, temperatura, hora, sta_ip...
//   GET  /api/status  wifi, ssid, sta_ip, ap_ip
//   GET  /api/on      encender
//   GET  /api/off     apagar (tambien cancela el temporizador)
//   GET  /api/timer?min=30   enciende y apaga a los N minutos
//   GET  /api/cancel  cancela el temporizador (no apaga)
//   GET  /api/scan    redes que ve el ESP32, ordenadas por senal
//   POST /api/wifi    {"ssid":"...","password":"..."}
//   POST /api/forget  {}  olvida la red guardada
// ============================================================

// ---------- AP de configuracion ----------
const char* AP_SSID = "ESP32-Ventilador";
const char* AP_PASS = "ventilador123";
IPAddress apIP(192, 168, 4, 1);
IPAddress apGateway(192, 168, 4, 1);
IPAddress apSubnet(255, 255, 255, 0);

// ---------- Red guardada (NVS) ----------
Preferences prefs;
String staSSID = "";
String staPass = "";

// Cambio de red pedido desde la app: se aplica en loop para
// poder responder al POST antes de desconectarse.
bool wifiCambioPendiente = false;
String nuevoSSID = "";
String nuevoPass = "";
bool wifiIntentando = false;
unsigned long wifiIntentoInicio = 0;
const unsigned long WIFI_TIMEOUT_MS = 20000;

// ---------- Clima (Guadalajara) ----------
const float LATITUD = 20.6597;
const float LONGITUD = -103.3496;

// ---------- Rele ----------
const int relePin = 18;
const int RELE_ON = LOW;
const int RELE_OFF = HIGH;

WebServer server(80);
bool ventiladorEncendido = false;

// ---------- Temperatura ----------
float temperatura = 0.0;
bool temperaturaValida = false;

// ---------- Temporizador ----------
bool temporizadorActivo = false;
unsigned long tiempoInicioTemporizador = 0;
unsigned long duracionTemporizador = 0;

// ---------- Clima ----------
unsigned long ultimaConsultaClima = 0;
const unsigned long intervaloClima = 10UL * 60UL * 1000UL;

// ---------- Utilidades JSON ----------
String extraerValorJSON(const String& json, const String& clave) {
  String busca = "\"" + clave + "\":\"";
  int inicio = json.indexOf(busca);
  if (inicio < 0) return "";
  inicio += busca.length();
  int fin = json.indexOf("\"", inicio);
  if (fin < 0) return "";
  return json.substring(inicio, fin);
}

String escaparJSON(const String& texto) {
  String r = texto;
  r.replace("\\", "\\\\");
  r.replace("\"", "\\\"");
  return r;
}

// ---------- Wi-Fi ----------
void conectarWiFiGuardada() {
  if (staSSID.length() == 0) {
    Serial.println("Sin red guardada: solo AP de configuracion");
    return;
  }
  Serial.print("Conectando a red guardada: ");
  Serial.println(staSSID);
  WiFi.begin(staSSID.c_str(), staPass.c_str());
  unsigned long inicio = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - inicio < 15000) {
    Serial.print(".");
    delay(250);
  }
  Serial.println();
  if (WiFi.status() == WL_CONNECTED) {
    Serial.print("Wi-Fi conectado. IP STA: ");
    Serial.println(WiFi.localIP());
  } else {
    Serial.println("No se pudo conectar a la red guardada. El AP sigue activo.");
  }
}

void aplicarCambioWiFi() {
  if (!wifiCambioPendiente) return;
  wifiCambioPendiente = false;
  staSSID = nuevoSSID;
  staPass = nuevoPass;
  Serial.print("Cambiando a red: ");
  Serial.println(staSSID);
  WiFi.disconnect();
  delay(500);
  WiFi.begin(staSSID.c_str(), staPass.c_str());
  wifiIntentando = true;
  wifiIntentoInicio = millis();
}

void vigilarConexionWiFi() {
  if (!wifiIntentando) return;
  if (WiFi.status() == WL_CONNECTED) {
    wifiIntentando = false;
    Serial.print("Wi-Fi conectado. IP STA: ");
    Serial.println(WiFi.localIP());
    actualizarTemperatura();
    return;
  }
  if (millis() - wifiIntentoInicio >= WIFI_TIMEOUT_MS) {
    wifiIntentando = false;
    Serial.println("No se pudo conectar a la red nueva. El AP sigue activo.");
  }
}

// ---------- Ventilador ----------
void encenderVentilador() {
  digitalWrite(relePin, RELE_ON);
  ventiladorEncendido = true;
  Serial.println("Ventilador ENCENDIDO");
}

void apagarVentilador() {
  digitalWrite(relePin, RELE_OFF);
  ventiladorEncendido = false;
  Serial.println("Ventilador APAGADO");
}

// ---------- Temperatura Open-Meteo ----------
void actualizarTemperatura() {
  if (WiFi.status() != WL_CONNECTED) return;
  WiFiClientSecure client;
  client.setInsecure();
  HTTPClient http;
  String url = "https://api.open-meteo.com/v1/forecast?"
    "latitude=" + String(LATITUD, 4) +
    "&longitude=" + String(LONGITUD, 4) +
    "&current=temperature_2m"
    "&timezone=America%2FMexico_City";
  Serial.println("Consultando Open-Meteo...");
  http.setTimeout(5000);
  if (!http.begin(client, url)) return;
  int codigo = http.GET();
  if (codigo == HTTP_CODE_OK) {
    String respuesta = http.getString();
    // 2026-11-27: "temperature_2m" aparece DOS veces en la respuesta:
    // en current_units vale "°C" y en current vale el número. El primer
    // indexOf encontraba el de current_units, substring "°C" daba
    // toFloat() = 0.0 y se marcaba como válida: por eso la temperatura
    // siempre salía 0.0 C. Se busca a partir de "current".
    int inicioCurrent = respuesta.indexOf("\"current\":");
    int pos = -1;
    if (inicioCurrent >= 0)
      pos = respuesta.indexOf("\"temperature_2m\":", inicioCurrent);
    if (pos < 0)
      pos = respuesta.indexOf("\"temperature_2m\":");
    if (pos >= 0) {
      pos += strlen("\"temperature_2m\":");
      int fin = respuesta.indexOf(",", pos);
      if (fin < 0) fin = respuesta.indexOf("}", pos);
      if (fin > pos) {
        temperatura = respuesta.substring(pos, fin).toFloat();
        temperaturaValida = true;
        Serial.print("Temperatura: ");
        Serial.print(temperatura, 1);
        Serial.println(" C");
      }
    } else temperaturaValida = false;
  } else {
    Serial.print("Error HTTP Open-Meteo: ");
    Serial.println(codigo);
    temperaturaValida = false;
  }
  http.end();
  ultimaConsultaClima = millis();
}

// ---------- Hora ----------
String obtenerHora() {
  struct tm t;
  if (!getLocalTime(&t)) return "--:--:--";
  char b[20]; strftime(b, sizeof(b), "%H:%M:%S", &t);
  return String(b);
}
String obtenerFecha() {
  struct tm t;
  if (!getLocalTime(&t)) return "--/--/----";
  char b[20]; strftime(b, sizeof(b), "%d/%m/%Y", &t);
  return String(b);
}

// ---------- Temporizador ----------
void actualizarTemporizador() {
  if (!temporizadorActivo) return;
  if (millis() - tiempoInicioTemporizador >= duracionTemporizador) {
    Serial.println("Temporizador terminado");
    temporizadorActivo = false;
    apagarVentilador();
  }
}

// ---------- API ----------
void apiEncender() {
  encenderVentilador();
  server.send(200, "application/json",
    "{\"ok\":true,\"mensaje\":\"Ventilador encendido\"}");
}

void apiApagar() {
  temporizadorActivo = false;
  apagarVentilador();
  server.send(200, "application/json",
    "{\"ok\":true,\"mensaje\":\"Ventilador apagado\"}");
}

void apiTemporizador() {
  if (!server.hasArg("min")) {
    server.send(400, "application/json",
      "{\"ok\":false,\"mensaje\":\"Falta parametro min\"}");
    return;
  }
  long minutos = server.arg("min").toInt();
  if (minutos < 1 || minutos > 1440) {
    server.send(400, "application/json",
      "{\"ok\":false,\"mensaje\":\"Valor invalido\"}");
    return;
  }
  duracionTemporizador = (unsigned long)minutos * 60UL * 1000UL;
  tiempoInicioTemporizador = millis();
  temporizadorActivo = true;
  encenderVentilador();
  String json = "{\"ok\":true,\"minutos\":" + String(minutos) +
    ",\"mensaje\":\"Temporizador iniciado\"}";
  server.send(200, "application/json", json);
}

void apiCancelar() {
  temporizadorActivo = false;
  server.send(200, "application/json",
    "{\"ok\":true,\"mensaje\":\"Temporizador cancelado\"}");
}

void apiInfo() {
  unsigned long restante = 0;
  if (temporizadorActivo) {
    unsigned long t = millis() - tiempoInicioTemporizador;
    if (t < duracionTemporizador) restante = (duracionTemporizador - t) / 1000;
  }
  String json = "{";
  json += "\"estado\":\""; json += ventiladorEncendido ? "ENCENDIDO" : "APAGADO"; json += "\",";
  json += "\"temperatura\":"; json += temperaturaValida ? String(temperatura, 1) : "\"--\""; json += ",";
  json += "\"hora\":\""; json += obtenerHora(); json += "\",";
  json += "\"fecha\":\""; json += obtenerFecha(); json += "\",";
  json += "\"encendido\":"; json += ventiladorEncendido ? "true" : "false"; json += ",";
  json += "\"temporizador\":"; json += temporizadorActivo ? "true" : "false"; json += ",";
  json += "\"restante\":"; json += String(restante); json += ",";
  json += "\"ssid\":\""; json += escaparJSON(staSSID); json += "\",";
  json += "\"wifi\":"; json += (WiFi.status() == WL_CONNECTED) ? "true" : "false"; json += ",";
  json += "\"sta_ip\":\""; json += WiFi.localIP().toString(); json += "\",";
  json += "\"ap_ip\":\""; json += WiFi.softAPIP().toString(); json += "\"";
  json += "}";
  server.send(200, "application/json", json);
}

void apiStatus() {
  String json = "{";
  json += "\"wifi\":"; json += (WiFi.status() == WL_CONNECTED) ? "true" : "false"; json += ",";
  json += "\"ssid\":\""; json += escaparJSON(staSSID); json += "\",";
  json += "\"ip\":\""; json += WiFi.localIP().toString(); json += "\",";
  json += "\"sta_ip\":\""; json += WiFi.localIP().toString(); json += "\",";
  json += "\"ap_ip\":\""; json += WiFi.softAPIP().toString(); json += "\"";
  json += "}";
  server.send(200, "application/json", json);
}

void apiScan() {
  Serial.println("Escaneando redes Wi-Fi...");
  int n = WiFi.scanNetworks(false);
  // Construir lista ordenada por RSSI sin duplicar SSID.
  String vistos[32];
  int vistosN = 0;
  String json = "{\"ok\":true,\"redes\":[";
  bool primero = true;
  // Pasadas por RSSI descendente: en cada pasada se toma la
  // red no vista con mejor senal.
  for (int k = 0; k < n && vistosN < 32; k++) {
    int mejor = -1;
    for (int i = 0; i < n; i++) {
      bool ya = false;
      for (int v = 0; v < vistosN; v++) if (vistos[v] == WiFi.SSID(i)) { ya = true; break; }
      if (ya) continue;
      if (mejor < 0 || WiFi.RSSI(i) > WiFi.RSSI(mejor)) mejor = i;
    }
    if (mejor < 0) break;
    String ssid = WiFi.SSID(mejor);
    if (ssid.length() == 0) { vistos[vistosN++] = ssid; continue; }
    vistos[vistosN++] = ssid;
    if (!primero) json += ",";
    primero = false;
    json += "{\"ssid\":\""; json += escaparJSON(ssid); json += "\",";
    json += "\"rssi\":"; json += String(WiFi.RSSI(mejor)); json += ",";
    json += "\"segura\":"; json += (WiFi.encryptionType(mejor) == WIFI_AUTH_OPEN) ? "false" : "true";
    json += "}";
  }
  json += "]}";
  WiFi.scanDelete();
  server.send(200, "application/json", json);
}

void apiWifi() {
  if (!server.hasArg("plain")) {
    server.send(400, "application/json",
      "{\"ok\":false,\"mensaje\":\"Falta body JSON\"}");
    return;
  }
  String body = server.arg("plain");
  String ssid = extraerValorJSON(body, "ssid");
  String pass = extraerValorJSON(body, "password");
  if (ssid.length() == 0) {
    server.send(400, "application/json",
      "{\"ok\":false,\"mensaje\":\"Falta ssid\"}");
    return;
  }
  prefs.begin("wifi", false);
  prefs.putString("ssid", ssid);
  prefs.putString("pass", pass);
  prefs.end();
  nuevoSSID = ssid;
  nuevoPass = pass;
  wifiCambioPendiente = true;
  String json = "{\"ok\":true,\"ssid\":\"" + escaparJSON(ssid) +
    "\",\"mensaje\":\"Red guardada. Conectando...\"}";
  server.send(200, "application/json", json);
  Serial.print("Red guardada desde la app: ");
  Serial.println(ssid);
}

void apiForget() {
  prefs.begin("wifi", false);
  prefs.clear();
  prefs.end();
  staSSID = "";
  staPass = "";
  WiFi.disconnect();
  server.send(200, "application/json",
    "{\"ok\":true,\"mensaje\":\"Red olvidada\"}");
  Serial.println("Red olvidada desde la app");
}

// ---------- GET alternativos (v2.3) ----------
// El GET de /api/scan funciona desde la app, pero el POST de
// /api/wifi daba "Connect timed out" estando el telefono en
// el AP. Por eso la app ahora configura por GET, que es el
// mismo verbo que ya funciona. Se mantiene el POST por
// compatibilidad. La clave va por HTTP local, igual que antes.
void guardarRed(const String& ssid, const String& pass) {
  prefs.begin("wifi", false);
  prefs.putString("ssid", ssid);
  prefs.putString("pass", pass);
  prefs.end();
  nuevoSSID = ssid;
  nuevoPass = pass;
  wifiCambioPendiente = true;
  Serial.print("Red guardada desde la app: ");
  Serial.println(ssid);
}

void apiWifiGet() {
  String ssid = server.arg("ssid");
  String pass = server.arg("password");
  if (ssid.length() == 0) {
    server.send(400, "application/json",
      "{\"ok\":false,\"mensaje\":\"Falta ssid\"}");
    return;
  }
  guardarRed(ssid, pass);
  String json = "{\"ok\":true,\"ssid\":\"" + escaparJSON(ssid) +
    "\",\"mensaje\":\"Red guardada. Conectando...\"}";
  server.send(200, "application/json", json);
}

void apiForgetGet() {
  apiForget();
}

void rutaNoEncontrada() {
  server.send(404, "application/json",
    "{\"ok\":false,\"mensaje\":\"Endpoint no encontrado\"}");
}

void configurarAPI() {
  server.on("/api/info", HTTP_GET, apiInfo);
  server.on("/api/on", HTTP_GET, apiEncender);
  server.on("/api/off", HTTP_GET, apiApagar);
  server.on("/api/timer", HTTP_GET, apiTemporizador);
  server.on("/api/cancel", HTTP_GET, apiCancelar);
  server.on("/api/status", HTTP_GET, apiStatus);
  server.on("/api/scan", HTTP_GET, apiScan);
  server.on("/api/wifi", HTTP_POST, apiWifi);
  server.on("/api/wifi", HTTP_GET, apiWifiGet);
  server.on("/api/forget", HTTP_POST, apiForget);
  server.on("/api/forget", HTTP_GET, apiForgetGet);
  server.onNotFound(rutaNoEncontrada);
}

// ---------- Setup / Loop ----------
void setup() {
  Serial.begin(115200);
  Serial.println();
  Serial.println("================================");
  Serial.println("   VENTILADOR ESP32 v2");
  Serial.println("================================");
  pinMode(relePin, OUTPUT);
  digitalWrite(relePin, RELE_OFF);
  ventiladorEncendido = false;

  prefs.begin("wifi", true);
  staSSID = prefs.getString("ssid", "");
  staPass = prefs.getString("pass", "");
  prefs.end();

  WiFi.mode(WIFI_AP_STA);
  WiFi.softAPConfig(apIP, apGateway, apSubnet);
  WiFi.softAP(AP_SSID, AP_PASS);
  Serial.print("AP: "); Serial.print(AP_SSID);
  Serial.print(" IP: "); Serial.println(WiFi.softAPIP());

  conectarWiFiGuardada();

  if (WiFi.status() == WL_CONNECTED) {
    if (MDNS.begin("ventilador")) Serial.println("mDNS: ventilador.local");
  }
  configTzTime("CST6", "pool.ntp.org", "time.nist.gov", "time.google.com");
  if (WiFi.status() == WL_CONNECTED) actualizarTemperatura();

  configurarAPI();
  server.begin();
  Serial.println("Servidor API iniciado");
  Serial.print("AP: http://"); Serial.println(WiFi.softAPIP());
  Serial.print("STA: http://"); Serial.println(WiFi.localIP());
  Serial.println("================================");
}

void loop() {
  server.handleClient();
  aplicarCambioWiFi();
  vigilarConexionWiFi();
  actualizarTemporizador();
  if (WiFi.status() == WL_CONNECTED &&
      millis() - ultimaConsultaClima >= intervaloClima) {
    actualizarTemperatura();
  }
}
