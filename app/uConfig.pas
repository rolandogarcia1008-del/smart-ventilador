unit uConfig;

interface

uses
  System.SysUtils,
  System.IniFiles,
  System.IOUtils;

// ---------------------------------------------------------------
// uConfig: UNA sola fuente de verdad para la conexion.
//   AP_URL    = http://192.168.4.1  (AP del ESP32, siempre activo)
//   ESP32_URL = http://<IP de la red de casa>  (control diario)
//               o AP_URL si todavia no hay red guardada.
//
// La app NUNCA tiene una IP fija en el codigo. La IP de casa se
// guarda en Documents/Ventilador.ini cuando uWiFi configura una
// red nueva, y se lee al arrancar. La clave Wi-Fi NO se guarda
// aqui: solo se envia al ESP32, que la guarda en su NVS.
// ---------------------------------------------------------------

const
  AP_URL = 'http://192.168.4.1';
  AP_IP = '192.168.4.1';
  AP_SSID = 'ESP32-Ventilador';
  AP_CLAVE = 'ventilador123';

var
  ESP32_URL: string;
  ESP32_IP: string;
  ESP32_SSID: string;

procedure CargarConfig;
procedure GuardarConfig;
procedure SetESP32IP(const AIP, ASSID: string);
procedure OlvidarRedGuardada;
function HayRedGuardada: Boolean;
function EsModoAP: Boolean;

implementation

function ArchivoINI: string;
begin
  Result := TPath.Combine(TPath.GetDocumentsPath, 'Ventilador.ini');
end;

procedure CargarConfig;
var
  Ini: TIniFile;
begin
  ESP32_IP := '';
  ESP32_SSID := '';
  ESP32_URL := AP_URL;
  try
    Ini := TIniFile.Create(ArchivoINI);
    try
      ESP32_IP := Trim(Ini.ReadString('ESP32', 'IP', ''));
      ESP32_SSID := Trim(Ini.ReadString('ESP32', 'SSID', ''));
      if ESP32_IP <> '' then
        ESP32_URL := 'http://' + ESP32_IP;
    finally
      Ini.Free;
    end;
  except
    ESP32_IP := '';
    ESP32_SSID := '';
    ESP32_URL := AP_URL;
  end;
end;

procedure GuardarConfig;
var
  Ini: TIniFile;
begin
  try
    Ini := TIniFile.Create(ArchivoINI);
    try
      Ini.WriteString('ESP32', 'IP', ESP32_IP);
      Ini.WriteString('ESP32', 'SSID', ESP32_SSID);
    finally
      Ini.Free;
    end;
  except
  end;
end;

procedure SetESP32IP(const AIP, ASSID: string);
begin
  ESP32_IP := Trim(AIP);
  ESP32_SSID := Trim(ASSID);
  if ESP32_IP <> '' then
    ESP32_URL := 'http://' + ESP32_IP
  else
    ESP32_URL := AP_URL;
  GuardarConfig;
end;

procedure OlvidarRedGuardada;
begin
  ESP32_IP := '';
  ESP32_SSID := '';
  ESP32_URL := AP_URL;
  GuardarConfig;
end;

function HayRedGuardada: Boolean;
begin
  Result := ESP32_IP <> '';
end;

function EsModoAP: Boolean;
begin
  Result := ESP32_URL = AP_URL;
end;

initialization
  CargarConfig;

end.
