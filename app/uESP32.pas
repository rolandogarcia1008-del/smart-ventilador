unit uESP32;

interface

uses
  System.SysUtils,
  System.Classes,
  System.JSON,
  System.NetEncoding,
  IdHTTP,
  IdException;

// ---------------------------------------------------------------
// uESP32 v2.3 - con Indy (TIdHTTP) en vez de TNetHTTPClient.
// v2.3: configurar por GET en vez de POST. El GET de /api/scan
// funcionaba estando en el AP, pero el POST de /api/wifi daba
// "Connect timed out" en el mismo AP. Por eso ConfigurarWiFi
// y OlvidarWiFi ahora usan GET, que es el verbo que ya funciona.
// Se pone tambien "Connection: close" porque el servidor del
// ESP32 solo atiende un cliente a la vez y el keep-alive lo
// dejaba colgado para la siguiente conexion.
// ---------------------------------------------------------------
// POR QUE EL CAMBIO:
//   TNetHTTPClient en Android pasa por Java (HttpURLConnection).
//   Por eso el error era literalmente:
//     java.io.IOException: Cleartext HTTP traffic not permitted
//   y por eso ni usesCleartextTraffic ni network_security_config
//   lo desbloquearon en tu proyecto: el manifiesto generado no
//   estaba aplicando esos cambios, o el archivo xml no llego
//   al telefono por Deployment.
//
//   Indy (TIdHTTP) NO pasa por Java: abre el socket TCP directo
//   desde Pascal. La politica de cleartext de Android es una
//   regla de la capa Java, asi que con Indy ese error ya no
//   puede salir. Si despues sale otro error (timeout, socket,
//   "No route to host"), ya sera un problema real de red/Wi-Fi,
//   no del manifiesto.
//
//   La interfaz publica NO cambia: mismos records, mismos
//   metodos, mismos endpoints. uMain y uWiFi no necesitan
//   ningun cambio. Solo reemplaza este archivo, Clean, Build
//   y Run. La version anterior con TNetHTTPClient queda en
//   uESP32_TNetHTTP.pas.bak por si quieres volver.
//
//   Indy viene incluido en RAD Studio. No hace falta instalar
//   nada. Para HTTP plano no hace falta OpenSSL ni IOHandler
//   SSL: no se usa HTTPS aqui.
//
// El cliente es sincrono: quien lo usa debe llamarlo dentro de
// un TTask (como hacen uMain y uWiFi) para no congelar la UI.
// Cada llamada crea su propio TIdHTTP, porque compartir uno
// entre hilos no es seguro.
//
// Endpoints del ESP32 v2 (ver ventilador_v2.ino):
//   GET  /api/info    -> estado, temperatura, hora, sta_ip...
//   GET  /api/status  -> wifi, ssid, sta_ip, ap_ip
//   GET  /api/on      -> encender
//   GET  /api/off     -> apagar
//   GET  /api/timer?min=N
//   GET  /api/cancel
//   GET  /api/scan    -> redes que ve el ESP32
//   GET  /api/wifi?ssid=X&password=Y  (v2.3, antes era POST)
//   GET  /api/forget  (v2.3, antes era POST)
// ---------------------------------------------------------------

type
  TRedWiFi = record
    SSID: string;
    RSSI: Integer;
    Segura: Boolean;
  end;

  TInfoESP32 = record
    Estado: string;          // ENCENDIDO / APAGADO
    Temperatura: Double;
    TemperaturaValida: Boolean;
    Hora: string;
    Fecha: string;
    Encendido: Boolean;
    Temporizador: Boolean;
    RestanteSeg: Integer;
    SSID: string;            // red de casa a la que esta el ESP32
    WiFi: Boolean;           // true si esta en STA
    STAIP: string;
    APIP: string;
  end;

  TESP32Client = class
  private
    FBaseURL: string;
    function GetTexto(const URL: string; TimeoutMs: Integer;
      out Texto: string; out Error: string): Boolean;
    function PostJSON(const URL, JSON: string;
      out Texto: string; out Error: string): Boolean;
    function EscaparJSON(const S: string): string;
  public
    constructor Create(const ABaseURL: string);
    property BaseURL: string read FBaseURL write FBaseURL;
    function GetInfo(out Info: TInfoESP32; out Error: string): Boolean;
    function Comando(const Path: string; out Mensaje: string;
      out Error: string): Boolean;
    function Scan(out Redes: TArray<TRedWiFi>; out Error: string): Boolean;
    function ConfigurarWiFi(const SSID, Password: string;
      out Error: string): Boolean;
    function OlvidarWiFi(out Error: string): Boolean;
  end;

implementation

constructor TESP32Client.Create(const ABaseURL: string);
begin
  inherited Create;
  FBaseURL := ABaseURL;
end;

function TESP32Client.EscaparJSON(const S: string): string;
begin
  Result := StringReplace(S, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '\"', [rfReplaceAll]);
end;

function TESP32Client.GetTexto(const URL: string; TimeoutMs: Integer;
  out Texto: string; out Error: string): Boolean;
var
  HTTP: TIdHTTP;
begin
  Result := False;
  Texto := '';
  Error := '';
  HTTP := TIdHTTP.Create(nil);
  try
    HTTP.ConnectTimeout := TimeoutMs;
    HTTP.ReadTimeout := TimeoutMs;
    HTTP.HandleRedirects := True;
    HTTP.Request.UserAgent := 'AVS2noF/2.3';
    HTTP.Request.Accept := 'application/json';
    HTTP.Request.Connection := 'close';
    try
      Texto := HTTP.Get(URL);
      Result := True;
    except
      on E: EIdHTTPProtocolException do
        Error := 'HTTP ' + E.ErrorCode.ToString + ' ' + E.Message;
      on E: Exception do
        Error := E.Message;
    end;
  finally
    HTTP.Free;
  end;
end;

function TESP32Client.PostJSON(const URL, JSON: string;
  out Texto: string; out Error: string): Boolean;
var
  HTTP: TIdHTTP;
  Body: TStringStream;
begin
  Result := False;
  Texto := '';
  Error := '';
  Body := TStringStream.Create(JSON, TEncoding.UTF8);
  try
    HTTP := TIdHTTP.Create(nil);
    try
      // POST de configuracion: el ESP32 puede tardar unos
      // segundos despues de un escaneo. 5 s era muy poco.
      HTTP.ConnectTimeout := 15000;
      HTTP.ReadTimeout := 15000;
      HTTP.HandleRedirects := True;
      HTTP.Request.UserAgent := 'AVS2noF/2.3';
      HTTP.Request.Accept := 'application/json';
      HTTP.Request.Connection := 'close';
      HTTP.Request.ContentType := 'application/json';
      HTTP.Request.CharSet := 'utf-8';
      try
        Texto := HTTP.Post(URL, Body);
        Result := True;
      except
        on E: EIdHTTPProtocolException do
          Error := 'HTTP ' + E.ErrorCode.ToString + ' ' + E.Message;
        on E: Exception do
          Error := E.Message;
      end;
    finally
      HTTP.Free;
    end;
  finally
    Body.Free;
  end;
end;

function TESP32Client.GetInfo(out Info: TInfoESP32; out Error: string): Boolean;
var
  Texto: string;
  Json: TJSONObject;
  TempVal: TJSONValue;
begin
  Result := False;
  Info.Estado := '';
  Info.Temperatura := 0;
  Info.TemperaturaValida := False;
  Info.Hora := '--:--:--';
  Info.Fecha := '';
  Info.Encendido := False;
  Info.Temporizador := False;
  Info.RestanteSeg := 0;
  Info.SSID := '';
  Info.WiFi := False;
  Info.STAIP := '';
  Info.APIP := '';

  if not GetTexto(FBaseURL + '/api/info', 3000, Texto, Error) then
    Exit;

  Json := TJSONObject.ParseJSONValue(Texto) as TJSONObject;
  if Json = nil then
  begin
    Error := 'Respuesta JSON invalida';
    Exit;
  end;
  try
    Info.Estado := Json.GetValue<string>('estado', '');
    Info.Hora := Json.GetValue<string>('hora', '--:--:--');
    Info.Fecha := Json.GetValue<string>('fecha', '');
    Info.SSID := Json.GetValue<string>('ssid', '');
    Info.STAIP := Json.GetValue<string>('sta_ip', '');
    Info.APIP := Json.GetValue<string>('ap_ip', '');
    Json.TryGetValue<Boolean>('encendido', Info.Encendido);
    Json.TryGetValue<Boolean>('temporizador', Info.Temporizador);
    Json.TryGetValue<Boolean>('wifi', Info.WiFi);
    Json.TryGetValue<Integer>('restante', Info.RestanteSeg);
    TempVal := Json.GetValue('temperatura');
    if TempVal is TJSONNumber then
    begin
      Info.Temperatura := (TempVal as TJSONNumber).AsDouble;
      Info.TemperaturaValida := True;
    end;
    Result := True;
  finally
    Json.Free;
  end;
end;

function TESP32Client.Comando(const Path: string; out Mensaje: string;
  out Error: string): Boolean;
var
  Texto: string;
  Json: TJSONObject;
begin
  Result := False;
  Mensaje := '';
  if not GetTexto(FBaseURL + Path, 3000, Texto, Error) then
    Exit;
  // El mensaje es opcional: si no es JSON valido, igual fue exito.
  Json := TJSONObject.ParseJSONValue(Texto) as TJSONObject;
  if Json <> nil then
  try
    Mensaje := Json.GetValue<string>('mensaje', '');
  finally
    Json.Free;
  end;
  Result := True;
end;

function TESP32Client.Scan(out Redes: TArray<TRedWiFi>; out Error: string): Boolean;
var
  Texto: string;
  Json: TJSONObject;
  Arr: TJSONArray;
  I: Integer;
  Obj: TJSONObject;
begin
  Result := False;
  SetLength(Redes, 0);
  // El escaneo en el ESP32 tarda varios segundos.
  if not GetTexto(FBaseURL + '/api/scan', 10000, Texto, Error) then
    Exit;
  Json := TJSONObject.ParseJSONValue(Texto) as TJSONObject;
  if Json = nil then
  begin
    Error := 'Respuesta JSON invalida';
    Exit;
  end;
  try
    Arr := Json.GetValue('redes') as TJSONArray;
    if Arr = nil then
    begin
      Error := 'Sin lista de redes';
      Exit;
    end;
    SetLength(Redes, Arr.Count);
    for I := 0 to Arr.Count - 1 do
    begin
      Obj := Arr.Items[I] as TJSONObject;
      Redes[I].SSID := '';
      Redes[I].RSSI := -100;
      Redes[I].Segura := True;
      if Obj <> nil then
      begin
        Redes[I].SSID := Obj.GetValue<string>('ssid', '');
        Obj.TryGetValue<Integer>('rssi', Redes[I].RSSI);
        Obj.TryGetValue<Boolean>('segura', Redes[I].Segura);
      end;
    end;
    Result := True;
  finally
    Json.Free;
  end;
end;

function TESP32Client.ConfigurarWiFi(const SSID, Password: string;
  out Error: string): Boolean;
var
  Texto, URL: string;
  Intento: Integer;
begin
  // v2.3: por GET, no por POST. El POST daba "Connect timed
  // out" estando en el AP, mientras el GET de /api/scan si
  // funcionaba. La clave va codificada en la URL, solo por
  // la red local, igual que antes iba en el body JSON.
  URL := FBaseURL + '/api/wifi?ssid=' +
    TNetEncoding.URL.Encode(SSID) +
    '&password=' + TNetEncoding.URL.Encode(Password);
  Result := False;
  for Intento := 1 to 3 do
  begin
    Result := GetTexto(URL, 15000, Texto, Error);
    if Result then
      Exit;
    TThread.Sleep(1000);
  end;
end;

function TESP32Client.OlvidarWiFi(out Error: string): Boolean;
var
  Texto: string;
begin
  Result := GetTexto(FBaseURL + '/api/forget', 15000, Texto, Error);
end;

end.
