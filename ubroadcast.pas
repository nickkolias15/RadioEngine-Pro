unit uBroadcast;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, Forms, Controls, Graphics, StdCtrls,
  Buttons, Dialogs, BASS, uBroadcastDSP, uSettings;

type
  TBroadcastConfig = record
    Enabled: boolean;
    ServerType: integer;
    Host: string;
    Port: integer;
    MountPoint: string;
    Password: string;
    Bitrate: integer;
    StationName: string;
    StationGenre: string;
    StationUrl: string;
    WriteNowPlaying: boolean;
    SaveDailyLogs: boolean;
  end;

  TBroadcastDlgHelper = class
  public
    Dlg: TForm;
    procedure OnConnectClick(Sender: TObject);
    procedure OnDisconnectClick(Sender: TObject);
    procedure OnCloseClick(Sender: TObject);
  end;

  TBASS_Encode_Start = function(handle: DWORD; cmdline: pchar;
    flags: DWORD; proc: Pointer; user: Pointer): DWORD; stdcall;
  TBASS_Encode_Stop = function(handle: DWORD): BOOL; stdcall;
  TBASS_Encode_IsActive = function(handle: DWORD): DWORD; stdcall;
  TBASS_Encode_CastInit = function(handle: DWORD;
    server, pass, content, Name, url, genre, desc, headers: pchar;
    bitrate: DWORD; pub: BOOL): BOOL; stdcall;
  TBASS_Encode_CastSetTitle = function(handle: DWORD; title, url: pchar): BOOL; stdcall;

var
  CastConfig: TBroadcastConfig;
  ActiveEncoder: DWORD = 0;

procedure LoadBroadcastConfig;
procedure SaveBroadcastConfig;
function IsStreamingLive: boolean;
function StartIcecastStream: boolean;
procedure StopIcecastStream;
procedure UpdateLiveMetadataAndLogs(const TrackTitle, TrackKindTag, DurationStr: string);
function ShowBroadcastDialog(AOwner: TComponent): boolean;

implementation

const
  BASS_ENCODE_NOHEAD = 1;
  BASS_ENCODE_FP_16BIT = 4;
  BASS_ENCODE_AUTOFREE = $40000;
  BASS_ENCODE_TYPE_MP3 = 'audio/mpeg';

var
  LibEnc: TLibHandle = 0;
  BASS_Encode_Start: TBASS_Encode_Start = nil;
  BASS_Encode_Stop: TBASS_Encode_Stop = nil;
  BASS_Encode_IsActive: TBASS_Encode_IsActive = nil;
  BASS_Encode_CastInit: TBASS_Encode_CastInit = nil;
  BASS_Encode_CastSetTitle: TBASS_Encode_CastSetTitle = nil;

function GetAppBaseDir: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
end;

function GetCfgPath: string;
var
  Dir: string;
begin
  Dir := GetAppConfigDir(False);
  if not DirectoryExists(Dir) then ForceDirectories(Dir);
  Result := IncludeTrailingPathDelimiter(Dir) + 'broadcast.ini';
end;

procedure LoadBroadcastConfig;
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(GetCfgPath);
  try
    CastConfig.ServerType := Ini.ReadInteger('Stream', 'ServerType', 0);
    CastConfig.Host := Ini.ReadString('Stream', 'Host', '127.0.0.1');
    CastConfig.Port := Ini.ReadInteger('Stream', 'Port', 8000);
    CastConfig.MountPoint := Ini.ReadString('Stream', 'MountPoint', '/stream');
    CastConfig.Password := Ini.ReadString('Stream', 'Password', 'hackme');
    CastConfig.Bitrate := Ini.ReadInteger('Stream', 'Bitrate', 128);
    CastConfig.StationName :=
      Ini.ReadString('Stream', 'StationName', 'RadioEngine Pro Live');
    CastConfig.StationGenre := Ini.ReadString('Stream', 'StationGenre', 'Various');
    CastConfig.StationUrl :=
      Ini.ReadString('Stream', 'StationUrl', 'http://localhost:8000');
    CastConfig.WriteNowPlaying := Ini.ReadBool('Files', 'WriteNowPlaying', True);
    CastConfig.SaveDailyLogs := Ini.ReadBool('Files', 'SaveDailyLogs', True);
  finally
    Ini.Free;
  end;
end;

procedure SaveBroadcastConfig;
var
  Ini: TIniFile;
begin
  Ini := TIniFile.Create(GetCfgPath);
  try
    Ini.WriteInteger('Stream', 'ServerType', CastConfig.ServerType);
    Ini.WriteString('Stream', 'Host', CastConfig.Host);
    Ini.WriteInteger('Stream', 'Port', CastConfig.Port);
    Ini.WriteString('Stream', 'MountPoint', CastConfig.MountPoint);
    Ini.WriteString('Stream', 'Password', CastConfig.Password);
    Ini.WriteInteger('Stream', 'Bitrate', CastConfig.Bitrate);
    Ini.WriteString('Stream', 'StationName', CastConfig.StationName);
    Ini.WriteString('Stream', 'StationGenre', CastConfig.StationGenre);
    Ini.WriteString('Stream', 'StationUrl', CastConfig.StationUrl);
    Ini.WriteBool('Files', 'WriteNowPlaying', CastConfig.WriteNowPlaying);
    Ini.WriteBool('Files', 'SaveDailyLogs', CastConfig.SaveDailyLogs);
  finally
    Ini.Free;
  end;
end;

procedure EnsureBassEncLoaded;
begin
  if LibEnc <> 0 then Exit;
  LibEnc := LoadLibrary('bassenc.dll');
  if LibEnc <> 0 then
  begin
    Pointer(BASS_Encode_Start) := GetProcAddress(LibEnc, 'BASS_Encode_Start');
    Pointer(BASS_Encode_Stop) := GetProcAddress(LibEnc, 'BASS_Encode_Stop');
    Pointer(BASS_Encode_IsActive) := GetProcAddress(LibEnc, 'BASS_Encode_IsActive');
    Pointer(BASS_Encode_CastInit) := GetProcAddress(LibEnc, 'BASS_Encode_CastInit');
    Pointer(BASS_Encode_CastSetTitle) :=
      GetProcAddress(LibEnc, 'BASS_Encode_CastSetTitle');
  end;
end;

function IsStreamingLive: boolean;
begin
  Result := (ActiveEncoder <> 0) and Assigned(BASS_Encode_IsActive) and
    (BASS_Encode_IsActive(ActiveEncoder) <> 0);
end;

procedure StopIcecastStream;
begin
  if (ActiveEncoder <> 0) and Assigned(BASS_Encode_Stop) then
  begin
    BASS_Encode_Stop(ActiveEncoder);
    ActiveEncoder := 0;
  end;
end;

function StartIcecastStream: boolean;
var
  CmdLine, ServerAddr, MountStr: string;
begin
  Result := False;
  EnsureBassEncLoaded;
  StopIcecastStream;

  if not Assigned(BASS_Encode_Start) then
  begin
    ShowMessage('bassenc.dll not found! Put bassenc.dll & lame.exe in the application folder.');
    Exit;
  end;
  if MasterMixer = 0 then Exit;

  CmdLine := Format('lame.exe -r -s %d -b %d -',
    [AppConfig.SampleRate, CastConfig.Bitrate]);
  ActiveEncoder := BASS_Encode_Start(MasterMixer, PChar(ansistring(CmdLine)),
    BASS_ENCODE_NOHEAD or BASS_ENCODE_FP_16BIT or BASS_ENCODE_AUTOFREE, nil, nil);
  if ActiveEncoder = 0 then
  begin
    ShowMessage('Could not start MP3 Encoder! Make sure lame.exe (64-bit) is in the app folder.');
    Exit;
  end;

  if CastConfig.ServerType = 0 then
  begin
    MountStr := Trim(CastConfig.MountPoint);
    if (MountStr <> '') and (MountStr <> '/') then MountStr := '/' + MountStr;
    ServerAddr := Format('%s:%d%s', [Trim(CastConfig.Host), CastConfig.Port, MountStr]);
  end
  else
    ServerAddr := Format('%s:%d', [Trim(CastConfig.Host), CastConfig.Port]);

  if Assigned(BASS_Encode_CastInit) then
  begin
    Result := BASS_Encode_CastInit(ActiveEncoder,
      PChar(ansistring(ServerAddr)), PChar(ansistring(CastConfig.Password)),
      BASS_ENCODE_TYPE_MP3, PChar(ansistring(CastConfig.StationName)),
      PChar(ansistring(CastConfig.StationUrl)),
      PChar(ansistring(CastConfig.StationGenre)), nil, nil,
      CastConfig.Bitrate, True);
  end;

  if not Result then
  begin
    StopIcecastStream;
    ShowMessage('Connection to Icecast/Shoutcast server failed! Check Host, Port, Mount and Password.');
  end;
end;

procedure UpdateLiveMetadataAndLogs(const TrackTitle, TrackKindTag, DurationStr: string);
var
  IsNonMusic: boolean;
  BroadcastTitle, LogDir, LogFile, LogLine: string;
  SL: TStringList;
  F: TextFile;
begin
  IsNonMusic := (TrackKindTag = 'AD/TIME') or (TrackKindTag = 'JINGLE');

  if IsNonMusic then
    BroadcastTitle := '' // Δεν μεταδίδονται metadata για Ads & Jingles
  else
    BroadcastTitle := Trim(TrackTitle);

  // 1. Αποστολή Metadata στον Icecast / Shoutcast Server (μόνο για μουσική, αλλιώς καθαρίζει τον τίτλο)
  if IsStreamingLive and Assigned(BASS_Encode_CastSetTitle) then
  begin
    if IsNonMusic then
      BASS_Encode_CastSetTitle(ActiveEncoder, PChar(ansistring(' ')), nil)
    else
      BASS_Encode_CastSetTitle(ActiveEncoder, PChar(ansistring(BroadcastTitle)), nil);
  end;

  // 2. Εγγραφή δυναμικού αρχείου nowplaying.txt (αδειάζει σε Ads/Jingles ώστε να μη βγαίνουν στον αέρα)
  if CastConfig.WriteNowPlaying then
  begin
    SL := TStringList.Create;
    try
      if not IsNonMusic then
        SL.Add(BroadcastTitle);
      SL.SaveToFile(GetAppBaseDir + 'nowplaying.txt');
    except
    end;
    SL.Free;
  end;

  // 3. Ημερήσιο Broadcast Log σε .txt (καταγράφει τα πάντα με ώρα για τον σταθμό)
  if CastConfig.SaveDailyLogs then
  begin
    try
      LogDir := GetAppBaseDir + 'logs' + DirectorySeparator;
      if not DirectoryExists(LogDir) then ForceDirectories(LogDir);
      LogFile := LogDir + FormatDateTime('yyyy-mm-dd', Now) + '.txt';
      LogLine := Format('[%s] [%-7s] %s (%s)',
        [FormatDateTime('hh:nn:ss', Now), TrackKindTag, TrackTitle, DurationStr]);

      AssignFile(F, LogFile);
      if FileExists(LogFile) then Append(F)
      else
        Rewrite(F);
      WriteLn(F, LogLine);
      CloseFile(F);
    except
    end;
  end;
end;

procedure TBroadcastDlgHelper.OnConnectClick(Sender: TObject);
begin
  Dlg.ModalResult := mrOk;
end;

procedure TBroadcastDlgHelper.OnDisconnectClick(Sender: TObject);
begin
  StopIcecastStream;
  Dlg.ModalResult := mrAbort;
end;

procedure TBroadcastDlgHelper.OnCloseClick(Sender: TObject);
begin
  Dlg.ModalResult := mrCancel;
end;

function MakeFlatB(AParent: TWinControl; X, Y, W, H: integer;
  const Cap: string; Col: TColor): TSpeedButton;
begin
  Result := TSpeedButton.Create(AParent);
  Result.Parent := AParent;
  Result.SetBounds(X, Y, W, H);
  Result.Caption := Cap;
  Result.Flat := True;
  Result.Transparent := False;
  Result.Color := Col;
  Result.Font.Color := clWhite;
  Result.Font.Style := [fsBold];
end;

function ShowBroadcastDialog(AOwner: TComponent): boolean;
var
  H: TBroadcastDlgHelper;
  CmbType, CmbBitrate: TComboBox;
  EdHost, EdPort, EdMount, EdPass, EdName, EdGenre: TEdit;
  ChkNowPlay, ChkLogs: TCheckBox;
  BtnConn, BtnDisc, BtnClose: TSpeedButton;
  Res: integer;
begin
  Result := False;
  LoadBroadcastConfig;
  H := TBroadcastDlgHelper.Create;
  H.Dlg := TForm.Create(AOwner);
  try
    H.Dlg.Caption := 'RadioEngine Pro - Icecast / Shoutcast Streaming & Logs';
    H.Dlg.Width := 500;
    H.Dlg.Height := 480;
    H.Dlg.Position := poMainFormCenter;
    H.Dlg.BorderStyle := bsDialog;
    H.Dlg.Color := $001E1E1E;
    H.Dlg.Font.Color := $00F2F2F2;
    H.Dlg.Font.Size := 10;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 20, 140, 22);
      Caption := 'Server Type:';
    end;
    CmbType := TComboBox.Create(H.Dlg);
    CmbType.Parent := H.Dlg;
    CmbType.SetBounds(175, 16, 295, 28);
    CmbType.Style := csDropDownList;
    CmbType.Items.Add('Icecast 2 Server');
    CmbType.Items.Add('Shoutcast v1 / v2');
    CmbType.ItemIndex := CastConfig.ServerType;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 58, 140, 22);
      Caption := 'Server IP / Host:';
    end;
    EdHost := TEdit.Create(H.Dlg);
    EdHost.Parent := H.Dlg;
    EdHost.SetBounds(175, 54, 195, 28);
    EdHost.Text := CastConfig.Host;
    EdHost.Color := $002D2D2D;
    EdHost.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(380, 58, 40, 22);
      Caption := 'Port:';
    end;
    EdPort := TEdit.Create(H.Dlg);
    EdPort.Parent := H.Dlg;
    EdPort.SetBounds(420, 54, 50, 28);
    EdPort.Text := IntToStr(CastConfig.Port);
    EdPort.Color := $002D2D2D;
    EdPort.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 96, 140, 22);
      Caption := 'Mount / SID:';
    end;
    EdMount := TEdit.Create(H.Dlg);
    EdMount.Parent := H.Dlg;
    EdMount.SetBounds(175, 92, 140, 28);
    EdMount.Text := CastConfig.MountPoint;
    EdMount.Color := $002D2D2D;
    EdMount.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(325, 96, 60, 22);
      Caption := 'Bitrate:';
    end;
    CmbBitrate := TComboBox.Create(H.Dlg);
    CmbBitrate.Parent := H.Dlg;
    CmbBitrate.SetBounds(385, 92, 85, 28);
    CmbBitrate.Style := csDropDownList;
    CmbBitrate.Items.Add('96');
    CmbBitrate.Items.Add('128');
    CmbBitrate.Items.Add('192');
    CmbBitrate.Items.Add('320');
    CmbBitrate.Text := IntToStr(CastConfig.Bitrate);
    if CmbBitrate.ItemIndex < 0 then CmbBitrate.ItemIndex := 1;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 134, 140, 22);
      Caption := 'Source Password:';
    end;
    EdPass := TEdit.Create(H.Dlg);
    EdPass.Parent := H.Dlg;
    EdPass.SetBounds(175, 130, 295, 28);
    EdPass.Text := CastConfig.Password;
    EdPass.PasswordChar := '*';
    EdPass.Color := $002D2D2D;
    EdPass.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 172, 140, 22);
      Caption := 'Station Name:';
    end;
    EdName := TEdit.Create(H.Dlg);
    EdName.Parent := H.Dlg;
    EdName.SetBounds(175, 168, 295, 28);
    EdName.Text := CastConfig.StationName;
    EdName.Color := $002D2D2D;
    EdName.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 210, 140, 22);
      Caption := 'Genre:';
    end;
    EdGenre := TEdit.Create(H.Dlg);
    EdGenre.Parent := H.Dlg;
    EdGenre.SetBounds(175, 206, 295, 28);
    EdGenre.Text := CastConfig.StationGenre;
    EdGenre.Color := $002D2D2D;
    EdGenre.Font.Color := clWhite;
    ChkNowPlay := TCheckBox.Create(H.Dlg);
    ChkNowPlay.Parent := H.Dlg;
    ChkNowPlay.SetBounds(24, 256, 440, 24);
    ChkNowPlay.Caption := 'Write live metadata to nowplaying.txt in app folder';
    ChkNowPlay.Checked := CastConfig.WriteNowPlaying;
    ChkNowPlay.Font.Color := $0080FF80;
    ChkLogs := TCheckBox.Create(H.Dlg);
    ChkLogs.Parent := H.Dlg;
    ChkLogs.SetBounds(24, 288, 440, 24);
    ChkLogs.Caption := 'Save daily broadcast logs to logs\YYYY-MM-DD.txt';
    ChkLogs.Checked := CastConfig.SaveDailyLogs;
    ChkLogs.Font.Color := $0032CD32;
    BtnConn := MakeFlatB(H.Dlg, 24, 345, 165, 42, '📡 Connect & Go Live', $00489E48);
    BtnConn.OnClick := @H.OnConnectClick;
    BtnDisc := MakeFlatB(H.Dlg, 198, 345, 145, 42, 'Disconnect', $004242B8);
    BtnDisc.OnClick := @H.OnDisconnectClick;
    BtnClose := MakeFlatB(H.Dlg, 352, 345, 118, 42, 'Save & Close', $003C3C3C);
    BtnClose.OnClick := @H.OnCloseClick;
    Res := H.Dlg.ShowModal;
    CastConfig.ServerType := CmbType.ItemIndex;
    CastConfig.Host := Trim(EdHost.Text);
    CastConfig.Port := StrToIntDef(EdPort.Text, 8000);
    CastConfig.MountPoint := Trim(EdMount.Text);
    CastConfig.Password := EdPass.Text;
    CastConfig.Bitrate := StrToIntDef(CmbBitrate.Text, 128);
    CastConfig.StationName := Trim(EdName.Text);
    CastConfig.StationGenre := Trim(EdGenre.Text);
    CastConfig.WriteNowPlaying := ChkNowPlay.Checked;
    CastConfig.SaveDailyLogs := ChkLogs.Checked;
    SaveBroadcastConfig;
    if Res = mrOk then
      Result := StartIcecastStream;
  finally
    H.Dlg.Free;
    H.Free;
  end;
end;

end.
