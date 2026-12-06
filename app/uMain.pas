unit uMain;

interface

uses
  System.SysUtils,
  System.Types,
  System.UITypes,
  System.Classes,
  System.JSON,
  System.Threading,
  FMX.Types,
  FMX.Controls,
  FMX.Forms,
  FMX.Graphics,
  FMX.Layouts,
  FMX.Objects,
  FMX.Dialogs,
  FMX.Memo.Types,
  FMX.ScrollBox,
  FMX.Memo,
  FMX.StdCtrls,
  FMX.Edit,
  FMX.Controls.Presentation,
  uESP32;

type
  TfrmMain = class(TForm)
    btnApagar: TButton;
    btnCancelar: TButton;
    btnEncender: TButton;
    btnOlvidar: TButton;
    btnTemporizador: TButton;
    btnWiFi: TButton;
    edtMinutos: TEdit;
    lblEstado: TLabel;
    lblHora: TLabel;
    lblRed: TLabel;
    lblTemperatura: TLabel;
    lblTemporizador: TLabel;
    lblTitulo: TLabel;
    layAcciones: TLayout;
    layTimer: TLayout;
    lblSubtitulo: TLabel;
    lblTimerTitulo: TLabel;
    memLog: TMemo;
    rectEstado: TRectangle;
    rectFondo: TRectangle;
    rectHeader: TRectangle;
    Timer1: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormActivate(Sender: TObject);
    procedure Timer1Timer(Sender: TObject);
    procedure btnWiFiClick(Sender: TObject);
    procedure btnEncenderClick(Sender: TObject);
    procedure btnApagarClick(Sender: TObject);
    procedure btnTemporizadorClick(Sender: TObject);
    procedure btnCancelarClick(Sender: TObject);
    procedure btnOlvidarClick(Sender: TObject);
  private
    FConsultando: Boolean;
    FEnCurso: Boolean;
    FUltimoEstado: string;
    procedure ActualizarEstado;
    procedure EjecutarComando(const Path, Nombre: string);
    procedure MostrarInfo(const Info: TInfoESP32);
    procedure AgregarLog(const Texto: string);
    function FormatoRestante(Segundos: Integer): string;
  public
  end;

var
  frmMain: TfrmMain;

implementation

{$R *.fmx}

uses
  uWiFi,
  uConfig;

procedure TfrmMain.AgregarLog(const Texto: string);
begin
  // El log no crece sin limite: se conservan las ultimas 80 lineas.
  while memLog.Lines.Count >= 80 do
    memLog.Lines.Delete(0);
  memLog.Lines.Add(FormatDateTime('hh:nn', Now) + ' - ' + Texto);
end;

function TfrmMain.FormatoRestante(Segundos: Integer): string;
begin
  Result := Format('%d:%2.2d', [Segundos div 60, Segundos mod 60]);
end;

procedure TfrmMain.MostrarInfo(const Info: TInfoESP32);
begin
  lblEstado.Text := 'Estado: ' + Info.Estado;
  if Info.TemperaturaValida then
    lblTemperatura.Text := 'Temperatura: ' +
      FormatFloat('0.0', Info.Temperatura) + ' °C'
  else
    lblTemperatura.Text := 'Temperatura: -- °C';
  lblHora.Text := 'Hora: ' + Info.Hora;
  if Info.Temporizador then
    lblTemporizador.Text := 'Temporizador: ' + FormatoRestante(Info.RestanteSeg)
  else
    lblTemporizador.Text := 'Temporizador: --';
  if Info.WiFi and (Info.SSID <> '') then
    lblRed.Text := 'Red: ' + Info.SSID + ' · ' + Info.STAIP
  else if Info.APIP <> '' then
    lblRed.Text := 'Red: AP ESP32 · ' + Info.APIP
  else
    lblRed.Text := 'Red: ' + ESP32_URL;
  if Info.Estado <> FUltimoEstado then
  begin
    FUltimoEstado := Info.Estado;
    if Info.Estado <> '' then
      AgregarLog('Estado: ' + Info.Estado);
  end;
end;

// ---------------------------------------------------------------
// ActualizarEstado: pregunta /api/info cada 5 segundos.
// Orden de intento:
//   1) la IP guardada (red de casa)
//   2) el AP 192.168.4.1 (si el telefono esta en el AP, el
//      control tambien funciona por ahi, solo cambia la red)
// Si responde por el AP, se cambia ESP32_URL al AP para que
// los botones usen esa ruta hasta que se configure otra red.
// ---------------------------------------------------------------
procedure TfrmMain.ActualizarEstado;
begin
  if FConsultando or FEnCurso then
    Exit;
  FConsultando := True;

  TTask.Run(
    procedure
    var
      Cliente: TESP32Client;
      Info: TInfoESP32;
      Error: string;
      Ok: Boolean;
      PorAP: Boolean;
    begin
      Ok := False;
      PorAP := False;
      Cliente := TESP32Client.Create(ESP32_URL);
      try
        Ok := Cliente.GetInfo(Info, Error);
        if not Ok and (ESP32_URL <> AP_URL) then
        begin
          Cliente.BaseURL := AP_URL;
          Ok := Cliente.GetInfo(Info, Error);
          PorAP := Ok;
        end;
      finally
        Cliente.Free;
      end;

      TThread.Queue(nil,
        procedure
        begin
          FConsultando := False;
          if Ok then
          begin
            if PorAP then
            begin
              ESP32_URL := AP_URL;
              AgregarLog('Conectado por el AP 192.168.4.1');
            end;
            MostrarInfo(Info);
          end
          else
            lblEstado.Text := 'Estado: Sin conexion';
        end);
    end);
end;

procedure TfrmMain.EjecutarComando(const Path, Nombre: string);
begin
  if FEnCurso then
  begin
    AgregarLog('Hay una operacion en curso');
    Exit;
  end;
  FEnCurso := True;
  AgregarLog('Enviando ' + Nombre + '...');

  TTask.Run(
    procedure
    var
      Cliente: TESP32Client;
      Mensaje, Error: string;
      Ok: Boolean;
    begin
      Cliente := TESP32Client.Create(ESP32_URL);
      try
        Ok := Cliente.Comando(Path, Mensaje, Error);
      finally
        Cliente.Free;
      end;
      TThread.Queue(nil,
        procedure
        begin
          FEnCurso := False;
          if Ok then
          begin
            if Mensaje <> '' then
              AgregarLog(Mensaje)
            else
              AgregarLog(Nombre + ': ejecutado');
            ActualizarEstado;
          end
          else
          begin
            lblEstado.Text := 'Estado: Sin conexion';
            AgregarLog(Nombre + ': ' + Error);
          end;
        end);
    end);
end;

procedure TfrmMain.btnEncenderClick(Sender: TObject);
begin
  EjecutarComando('/api/on', 'ENCENDER');
end;

procedure TfrmMain.btnApagarClick(Sender: TObject);
begin
  EjecutarComando('/api/off', 'APAGAR');
end;

procedure TfrmMain.btnTemporizadorClick(Sender: TObject);
var
  Minutos: Integer;
begin
  if not TryStrToInt(Trim(edtMinutos.Text), Minutos) then
  begin
    ShowMessage('Introduce una cantidad valida de minutos.');
    Exit;
  end;
  if (Minutos < 1) or (Minutos > 1440) then
  begin
    ShowMessage('Introduce un valor entre 1 y 1440 minutos.');
    Exit;
  end;
  EjecutarComando('/api/timer?min=' + Minutos.ToString, 'TEMPORIZADOR');
end;

procedure TfrmMain.btnCancelarClick(Sender: TObject);
begin
  // Ojo: en el ESP32, cancelar solo detiene el conteo,
  // no apaga el ventilador. Para apagarlo usa APAGAR.
  EjecutarComando('/api/cancel', 'CANCELAR');
end;

procedure TfrmMain.btnWiFiClick(Sender: TObject);
begin
{$IFDEF MSWINDOWS}
  frmWiFi.ShowModal;
{$ELSE}
  frmWiFi.Show;
{$ENDIF}
  CargarConfig;
  ActualizarEstado;
end;

procedure TfrmMain.btnOlvidarClick(Sender: TObject);
begin
  // Olvida la red en la APP. Para olvidarla tambien en el
  // ESP32, usa CONEXION > Olvidar en el ESP32 (o el boton
  // de uWiFi). Aqui solo se vuelve al AP para reconfigurar.
  OlvidarRedGuardada;
  FUltimoEstado := '';
  lblEstado.Text := 'Estado: Conectando...';
  AgregarLog('Red olvidada en la app. Usa Wi-Fi para configurar otra.');
  ShowMessage('Red olvidada en la app.' + sLineBreak +
    'Conecta tu telefono al Wi-Fi ESP32-Ventilador y pulsa Wi-Fi para configurar otra red.');
  ActualizarEstado;
end;

procedure TfrmMain.Timer1Timer(Sender: TObject);
begin
  ActualizarEstado;
end;

procedure TfrmMain.FormCreate(Sender: TObject);
begin
  Timer1.Interval := 5000;
  FConsultando := False;
  FEnCurso := False;
  FUltimoEstado := '';
  CargarConfig;
  lblEstado.Text := 'Estado: Conectando...';
  lblTemperatura.Text := 'Temperatura: -- °C';
  lblHora.Text := 'Hora: --:--:--';
  lblTemporizador.Text := 'Temporizador: --';
  if HayRedGuardada then
    lblRed.Text := 'Red: ' + ESP32_SSID + ' · ' + ESP32_IP
  else
    lblRed.Text := 'Red: sin configurar (usa Wi-Fi)';
  AgregarLog('Aplicacion iniciada');
  AgregarLog('ESP32: ' + ESP32_URL);
  ActualizarEstado;
end;

procedure TfrmMain.FormActivate(Sender: TObject);
begin
  // Al volver de uWiFi, la IP puede haber cambiado.
  CargarConfig;
end;

end.
