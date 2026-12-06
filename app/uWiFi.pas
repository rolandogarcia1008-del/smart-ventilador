unit uWiFi;

interface

uses
  System.SysUtils,
  System.Types,
  System.Classes,
  System.JSON,
  System.Threading,
  FMX.Types,
  FMX.Controls,
  FMX.Forms,
  FMX.Dialogs,
  FMX.StdCtrls,
  FMX.Edit,
  FMX.ListBox,
  FMX.Layouts,
  FMX.Objects,
  FMX.Controls.Presentation,
  uESP32;

type
  TfrmWiFi = class(TForm)
    btnAjustesWiFi: TButton;
    btnConectar: TButton;
    btnEscanear: TButton;
    btnOlvidarESP: TButton;
    btnRegresar: TButton;
    edtClave: TEdit;
    edtSSID: TEdit;
    ListBox1: TListBox;
    lPaso: TLabel;
    lpass: TLabel;
    lRedSel: TLabel;
    lTitulo: TLabel;
    lblNota: TLabel;
    lblSubtitulo: TLabel;
    rectFondo: TRectangle;
    rectHeader: TRectangle;
    rectLista: TRectangle;
    rectPasos: TRectangle;
    procedure FormCreate(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure btnRegresarClick(Sender: TObject);
    procedure btnEscanearClick(Sender: TObject);
    procedure btnConectarClick(Sender: TObject);
    procedure btnOlvidarESPClick(Sender: TObject);
    procedure btnAjustesWiFiClick(Sender: TObject);
    procedure ListBox1ItemClick(const Sender: TObject; const AItem: TListBoxItem);
  private
    FRedSeleccionada: string;
    FBuscando: Boolean;
    FEnviando: Boolean;
    FURLConfig: string;
    procedure EscanearRedes;
    procedure EnviarConfigWiFi;
    procedure AbrirAjustesWiFi;
    function ExtraerSSID(const TextoItem: string): string;
  public
  end;

var
  frmWiFi: TfrmWiFi;

implementation

{$R *.fmx}
{$R *.LgXhdpiTb.fmx ANDROID}
{$R *.NmXhdpiPh.fmx ANDROID}

uses
  uConfig
{$IFDEF ANDROID}
  , Androidapi.JNI.GraphicsContentViewText,
  Androidapi.JNI.JavaTypes,
  Androidapi.Helpers
{$ENDIF}
  ;

procedure TfrmWiFi.FormCreate(Sender: TObject);
begin
  FRedSeleccionada := '';
  FBuscando := False;
  FEnviando := False;
  FURLConfig := AP_URL;
  edtClave.Password := True;
  edtClave.MaxLength := 63;
  edtClave.TextPrompt := 'Contraseña de la red Wi-Fi';
  edtSSID.TextPrompt := 'O escribe el nombre de la red (SSID)';
  lRedSel.Text := 'Red: (ninguna)';
  lPaso.Text := '1) Pulsa "Abrir ajustes Wi-Fi" y conectate a ESP32-Ventilador.' +
    '  2) Vuelve aqui, pulsa Buscar redes y elige tu red.' +
    '  3) Escribe la clave, pulsa CONECTAR y luego cambia el telefono a esa red.';
end;

procedure TfrmWiFi.FormShow(Sender: TObject);
begin
  if ListBox1.Count = 0 then
    EscanearRedes;
end;

procedure TfrmWiFi.btnRegresarClick(Sender: TObject);
begin
  Close;
end;

function TfrmWiFi.ExtraerSSID(const TextoItem: string): string;
var
  P: Integer;
begin
  P := Pos(' (', TextoItem);
  if P > 0 then
    Result := Copy(TextoItem, 1, P - 1)
  else
    Result := Trim(TextoItem);
end;

procedure TfrmWiFi.ListBox1ItemClick(const Sender: TObject;
  const AItem: TListBoxItem);
begin
  if AItem = nil then
    Exit;
  FRedSeleccionada := ExtraerSSID(AItem.Text);
  edtSSID.Text := FRedSeleccionada;
  lRedSel.Text := 'Red: ' + FRedSeleccionada;
end;

// Abre los Ajustes Wi-Fi del telefono para conectarse al AP.
// En Android es un Intent con la accion "android.settings.WIFI_SETTINGS".
// En Windows solo avisa, porque ahi se cambia en la barra de tareas.
procedure TfrmWiFi.AbrirAjustesWiFi;
{$IFDEF ANDROID}
var
  Intent: JIntent;
{$ENDIF}
begin
{$IFDEF ANDROID}
  try
    Intent := TJIntent.JavaClass.init(
      StringToJString('android.settings.WIFI_SETTINGS'));
    TAndroidHelper.Activity.startActivity(Intent);
  except
    on E: Exception do
      ShowMessage('No pude abrir los ajustes Wi-Fi: ' + E.Message +
        sLineBreak + 'Abrelos manualmente y conectate a ESP32-Ventilador.');
  end;
{$ELSE}
  ShowMessage('Conecta tu telefono / PC al Wi-Fi ESP32-Ventilador ' +
    '(clave: ' + AP_CLAVE + ') y luego pulsa Buscar redes.');
{$ENDIF}
end;

procedure TfrmWiFi.btnAjustesWiFiClick(Sender: TObject);
begin
  AbrirAjustesWiFi;
end;

procedure TfrmWiFi.btnEscanearClick(Sender: TObject);
begin
  EscanearRedes;
end;

// ---------------------------------------------------------------
// Escanear: lo hace el ESP32, no el telefono.
// En Android Delphi no puede listar redes Wi-Fi, por eso se usa
// GET /api/scan del ESP32. Se prueba primero el AP con GetInfo
// (2026-11-27) y luego la IP guardada, para no quemar 10 s contra
// una IP muerta cuando el ESP32 esta en wifi:false.
// ---------------------------------------------------------------
procedure TfrmWiFi.EscanearRedes;
begin
  if FBuscando then
    Exit;
  FBuscando := True;
  btnEscanear.Enabled := False;
  ListBox1.Items.Clear;
  lRedSel.Text := 'Red: (ninguna)';
  FRedSeleccionada := '';

  TTask.Run(
    procedure
    var
      Cliente: TESP32Client;
      Redes: TArray<TRedWiFi>;
      Info: TInfoESP32;
      Error: string;
      Ok: Boolean;
      URLs: TArray<string>;
      URL: string;
      BaseElegida: string;
    begin
      Ok := False;
      Error := '';
      BaseElegida := '';
      // 2026-11-27: probar primero el AP con GetInfo (3 s por
      // intento) y escanear solo donde el ESP32 responde ahora.
      // Antes se probaba la IP guardada primero y el Scan (10 s)
      // quemaba el tiempo contra una IP muerta cuando el ESP32
      // estaba en wifi:false.
      URLs := TArray<string>.Create(AP_URL, ESP32_URL);
      for URL in URLs do
      begin
        Cliente := TESP32Client.Create(URL);
        try
          if Cliente.GetInfo(Info, Error) then
          begin
            BaseElegida := URL;
            Break;
          end;
        finally
          Cliente.Free;
        end;
      end;
      if BaseElegida <> '' then
      begin
        Cliente := TESP32Client.Create(BaseElegida);
        try
          Ok := Cliente.Scan(Redes, Error);
          if Ok then
            FURLConfig := BaseElegida;
        finally
          Cliente.Free;
        end;
      end;

      TThread.Queue(nil,
        procedure
        var
          I: Integer;
          ItemTexto: string;
        begin
          FBuscando := False;
          btnEscanear.Enabled := True;
          if not Ok then
          begin
            ShowMessage('No se pudo escanear: ' + Error + sLineBreak +
              'Pulsa "Abrir ajustes Wi-Fi", conectate a ESP32-Ventilador y busca de nuevo.');
            Exit;
          end;
          ListBox1.Items.BeginUpdate;
          try
            ListBox1.Items.Clear;
            for I := 0 to Length(Redes) - 1 do
            begin
              if Redes[I].SSID = '' then
                Continue;
              ItemTexto := Redes[I].SSID + ' (' +
                Redes[I].RSSI.ToString + ' dBm)';
              ListBox1.Items.Add(ItemTexto);
            end;
          finally
            ListBox1.Items.EndUpdate;
          end;
          if ListBox1.Count = 0 then
            ShowMessage('No se encontraron redes. Acerca el ESP32 al router y busca de nuevo.')
          else
            ShowMessage('Toca una red, escribe su clave y pulsa CONECTAR.');
        end);
    end);
end;

procedure TfrmWiFi.btnConectarClick(Sender: TObject);
begin
  EnviarConfigWiFi;
end;

// ---------------------------------------------------------------
// Enviar config: GET /api/wifi (v2.3) al ESP32 y luego leer la IP
// nueva por el AP (/api/info -> sta_ip). El AP sigue activo en
// el ESP32 v2, asi que esa lectura funciona aunque el telefono
// siga conectado al AP. La IP queda guardada en uConfig.
// ---------------------------------------------------------------
procedure TfrmWiFi.EnviarConfigWiFi;
var
  SSID, Clave: string;
begin
  if FEnviando then
    Exit;
  SSID := Trim(edtSSID.Text);
  if SSID = '' then
    SSID := FRedSeleccionada;
  Clave := edtClave.Text;
  if SSID = '' then
  begin
    ShowMessage('Elige una red de la lista o escribe su nombre (SSID).');
    Exit;
  end;

  FEnviando := True;
  btnConectar.Enabled := False;

  TTask.Run(
    procedure
    var
      Cliente: TESP32Client;
      Info: TInfoESP32;
      Error: string;
      Ok: Boolean;
      NuevaIP: string;
      Intento: Integer;
      URLs: TArray<string>;
      URL: string;
      Alcanzable: Boolean;
    begin
      // 1) Verificar que el telefono SIGUE conectado al ESP32
      // antes de enviar. Android suele cambiarse solo del AP
      // (sin internet) a la red de casa, y entonces el envio a
      // 192.168.4.1 da "Connect timed out" o "Socket Error #113"
      // aunque el escaneo acababa de funcionar. Se prueban las
      // URLs en orden: la del escaneo, el AP y la guardada.
      Alcanzable := False;
      URLs := TArray<string>.Create(FURLConfig, AP_URL, ESP32_URL);
      for URL in URLs do
      begin
        Cliente := TESP32Client.Create(URL);
        try
          if Cliente.GetInfo(Info, Error) then
          begin
            FURLConfig := URL;
            Alcanzable := True;
            Break;
          end;
        finally
          Cliente.Free;
        end;
      end;

      Ok := False;
      if not Alcanzable then
        Error := 'Telefono ya no conectado al ESP32'
      else
      begin
        Cliente := TESP32Client.Create(FURLConfig);
        try
          Ok := Cliente.ConfigurarWiFi(SSID, Clave, Error);
        finally
          Cliente.Free;
        end;
      end;

      NuevaIP := '';
      if Ok then
      begin
        // Esperar hasta ~24 s a que el ESP32 se conecte y de su IP.
        for Intento := 1 to 12 do
        begin
          Sleep(2000);
          Cliente := TESP32Client.Create(AP_URL);
          try
            if Cliente.GetInfo(Info, Error) then
            begin
              NuevaIP := Info.STAIP;
              if (NuevaIP <> '') and (NuevaIP <> '0.0.0.0') then
                Break;
            end;
          finally
            Cliente.Free;
          end;
        end;
      end;

      TThread.Queue(nil,
        procedure
        begin
          FEnviando := False;
          btnConectar.Enabled := True;
          if not Ok then
          begin
            if not Alcanzable then
              ShowMessage('No se pudo enviar: el telefono ya no esta conectado al ESP32.' + sLineBreak +
                'Android se cambia solo del AP (sin internet) a tu red de casa.' + sLineBreak +
                'Vuelve a Ajustes Wi-Fi, conectate a ESP32-Ventilador, ' +
                'desactiva los datos moviles un momento, pulsa Buscar redes y luego CONECTAR sin salir de la app.')
            else
              ShowMessage('No se pudo enviar: ' + Error + sLineBreak +
                'Revisa en Ajustes Wi-Fi a que red esta conectado el telefono: ' +
                'para configurar debe estar en ESP32-Ventilador o en la red donde ya esta el ESP32.');
            Exit;
          end;
          if NuevaIP <> '' then
          begin
            SetESP32IP(NuevaIP, SSID);
            edtClave.Text := '';
            ShowMessage('Listo. El ESP32 ya esta en "' + SSID +
              '" con IP ' + NuevaIP + '.' + sLineBreak +
              'Ahora cambia tu telefono a esa red Wi-Fi y vuelve a la pantalla principal.');
          end
          else
          begin
            ShowMessage('Se guardo la red, pero no pude leer la IP nueva.' + sLineBreak +
              'Cambia tu telefono a la red "' + SSID +
              '" y vuelve a la pantalla principal; si sigue sin conectar, abre Wi-Fi de nuevo.');
          end;
        end);
    end);
end;

// Olvida la red guardada EN EL ESP32 (POST /api/forget) y en la app.
procedure TfrmWiFi.btnOlvidarESPClick(Sender: TObject);
begin
  TTask.Run(
    procedure
    var
      Cliente: TESP32Client;
      Error: string;
    begin
      Cliente := TESP32Client.Create(ESP32_URL);
      try
        Cliente.OlvidarWiFi(Error);
      finally
        Cliente.Free;
      end;
      // Tambien se intenta por el AP, por si la IP guardada ya no responde.
      Cliente := TESP32Client.Create(AP_URL);
      try
        Cliente.OlvidarWiFi(Error);
      finally
        Cliente.Free;
      end;
      TThread.Queue(nil,
        procedure
        begin
          OlvidarRedGuardada;
          ListBox1.Items.Clear;
          ShowMessage('Red olvidada en el ESP32 y en la app.' + sLineBreak +
            'Conectate al AP ESP32-Ventilador para configurar otra red.');
        end);
    end);
end;

end.
