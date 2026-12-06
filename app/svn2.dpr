program svn2;

uses
  System.StartUpCopy,
  FMX.Forms,
  uMain in 'uMain.pas' {frmMain},
  uWiFi in 'uWiFi.pas' {frmWiFi},
  uConfig in 'uConfig.pas',
  uESP32 in 'uESP32.pas';

{$R *.res}

begin
  Application.Initialize;
  Application.CreateForm(TfrmMain, frmMain);
  Application.CreateForm(TfrmWiFi, frmWiFi);
  Application.Run;
end.
