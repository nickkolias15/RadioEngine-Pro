unit uSettings;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, Forms, Controls, Graphics, StdCtrls,
  Buttons, Spin, Dialogs, BASS, uBroadcastDSP;

type
  TRadioConfig = record
    DriverMode: integer;
    VstPluginPath: string;
    CrossfadeMusicSec: integer;
    CrossfadeJingleSec: integer;
    CrossfadeAdsSec: integer;
    EnableAutoCue: boolean;
    DuckingVolume: integer;
    OutputDevice: integer;
    InputDevice: integer;
    SampleRate: integer;
    EnableCompressor: boolean;
    CartFiles: array[0..7] of string;
  end;

  TSettingsHelper = class
  public
    Dlg: TForm;
    EdVstPath: TEdit;
    VstDlg: TOpenDialog;
    procedure OnPickVstClick(Sender: TObject);
    procedure OnOpenVstEditorClick(Sender: TObject);
    procedure OnClearVstClick(Sender: TObject);
    procedure OnSaveClick(Sender: TObject);
    procedure OnCancelClick(Sender: TObject);
  end;

var
  AppConfig: TRadioConfig;

procedure LoadSettings;
procedure SaveSettings;
function ShowSettingsDialog(AOwner: TComponent): boolean;

implementation

procedure TSettingsHelper.OnPickVstClick(Sender: TObject);
begin
  if VstDlg.Execute then
  begin
    EdVstPath.Text := VstDlg.FileName;
    LoadVstPlugin(EdVstPath.Text);
  end;
end;

procedure TSettingsHelper.OnOpenVstEditorClick(Sender: TObject);
begin
  if (ActiveVstHandle = 0) and FileExists(EdVstPath.Text) then
    LoadVstPlugin(EdVstPath.Text);
  OpenVstEditorWindow(Dlg);
end;

procedure TSettingsHelper.OnClearVstClick(Sender: TObject);
begin
  EdVstPath.Text := '';
  UnloadVstPlugin;
end;

procedure TSettingsHelper.OnSaveClick(Sender: TObject);
begin
  Dlg.ModalResult := mrOk;
end;

procedure TSettingsHelper.OnCancelClick(Sender: TObject);
begin
  Dlg.ModalResult := mrCancel;
end;

function GetConfigFilePath: string;
var
  Dir: string;
begin
  Dir := GetAppConfigDir(False);
  if not DirectoryExists(Dir) then
    ForceDirectories(Dir);
  Result := IncludeTrailingPathDelimiter(Dir) + 'radioengine.ini';
end;

procedure LoadSettings;
var
  Ini: TIniFile;
  i: integer;
begin
  Ini := TIniFile.Create(GetConfigFilePath);
  try
    AppConfig.DriverMode := Ini.ReadInteger('Audio', 'DriverMode', 0);
    AppConfig.VstPluginPath := Ini.ReadString('Audio', 'VstPluginPath', '');
    AppConfig.CrossfadeMusicSec := Ini.ReadInteger('Audio', 'CrossfadeMusicSec', 4);
    AppConfig.CrossfadeJingleSec := Ini.ReadInteger('Audio', 'CrossfadeJingleSec', 1);
    AppConfig.CrossfadeAdsSec := Ini.ReadInteger('Audio', 'CrossfadeAdsSec', 0);
    AppConfig.EnableAutoCue := Ini.ReadBool('Audio', 'EnableAutoCue', True);
    AppConfig.DuckingVolume := Ini.ReadInteger('Audio', 'DuckingVolume', 25);
    AppConfig.OutputDevice := Ini.ReadInteger('Audio', 'OutputDevice', -1);
    AppConfig.InputDevice := Ini.ReadInteger('Audio', 'InputDevice', -1);
    AppConfig.SampleRate := Ini.ReadInteger('Audio', 'SampleRate', 48000);
    AppConfig.EnableCompressor := Ini.ReadBool('Audio', 'EnableCompressor', True);
    if AppConfig.DuckingVolume < 5 then AppConfig.DuckingVolume := 25;
    for i := 0 to 7 do
      AppConfig.CartFiles[i] := Ini.ReadString('CartWall', 'Slot' + IntToStr(i), '');
  finally
    Ini.Free;
  end;
end;

procedure SaveSettings;
var
  Ini: TIniFile;
  i: integer;
begin
  Ini := TIniFile.Create(GetConfigFilePath);
  try
    Ini.WriteInteger('Audio', 'DriverMode', AppConfig.DriverMode);
    Ini.WriteString('Audio', 'VstPluginPath', AppConfig.VstPluginPath);
    Ini.WriteInteger('Audio', 'CrossfadeMusicSec', AppConfig.CrossfadeMusicSec);
    Ini.WriteInteger('Audio', 'CrossfadeJingleSec', AppConfig.CrossfadeJingleSec);
    Ini.WriteInteger('Audio', 'CrossfadeAdsSec', AppConfig.CrossfadeAdsSec);
    Ini.WriteBool('Audio', 'EnableAutoCue', AppConfig.EnableAutoCue);
    Ini.WriteInteger('Audio', 'DuckingVolume', AppConfig.DuckingVolume);
    Ini.WriteInteger('Audio', 'OutputDevice', AppConfig.OutputDevice);
    Ini.WriteInteger('Audio', 'InputDevice', AppConfig.InputDevice);
    Ini.WriteInteger('Audio', 'SampleRate', AppConfig.SampleRate);
    Ini.WriteBool('Audio', 'EnableCompressor', AppConfig.EnableCompressor);
    for i := 0 to 7 do
      Ini.WriteString('CartWall', 'Slot' + IntToStr(i), AppConfig.CartFiles[i]);
  finally
    Ini.Free;
  end;
end;

function MakeBtn(AParent: TWinControl; X, Y, W, H: integer; const Cap: string;
  Col: TColor): TSpeedButton;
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

function ShowSettingsDialog(AOwner: TComponent): boolean;
var
  H: TSettingsHelper;
  CmbDriver, CmbOut, CmbIn, CmbRate: TComboBox;
  SpnXfMusic, SpnXfJingle, SpnXfAds, SpnDucking: TSpinEdit;
  ChkComp, ChkCue: TCheckBox;
  BtnPickVst, BtnEditVst, BtnClrVst, BtnSave, BtnCancel: TSpeedButton;
  DevInfo: BASS_DEVICEINFO;
  idx, selIdx: integer;
  OutDevIds, InDevIds: array of integer;
begin
  Result := False;
  H := TSettingsHelper.Create;
  H.Dlg := TForm.Create(AOwner);
  H.VstDlg := TOpenDialog.Create(H.Dlg);
  H.VstDlg.Filter := '64-bit VST2 Plugin (*.dll)|*.dll';
  try
    H.Dlg.Caption := 'RadioEngine Pro - Broadcast Audio, ASIO/WASAPI & VST Settings';
    H.Dlg.Width := 560;
    H.Dlg.Height := 565;
    H.Dlg.Position := poMainFormCenter;
    H.Dlg.BorderStyle := bsDialog;
    H.Dlg.Color := $001E1E1E;
    H.Dlg.Font.Color := $00F2F2F2;
    H.Dlg.Font.Size := 10;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 18, 175, 22);
      Caption := 'Audio Driver Mode:';
      Font.Style := [fsBold];
    end;
    CmbDriver := TComboBox.Create(H.Dlg);
    CmbDriver.Parent := H.Dlg;
    CmbDriver.SetBounds(205, 14, 325, 28);
    CmbDriver.Style := csDropDownList;
    CmbDriver.Items.Add('Standard WASAPI / DirectSound (Recommended)');
    CmbDriver.Items.Add('WASAPI Exclusive Mode (Low Latency)');
    CmbDriver.Items.Add('ASIO Professional Audio Driver');
    if (AppConfig.DriverMode >= 0) and (AppConfig.DriverMode <= 2) then
      CmbDriver.ItemIndex := AppConfig.DriverMode
    else
      CmbDriver.ItemIndex := 0;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 56, 175, 22);
      Caption := 'Output Sound Card:';
    end;
    CmbOut := TComboBox.Create(H.Dlg);
    CmbOut.Parent := H.Dlg;
    CmbOut.SetBounds(205, 52, 325, 28);
    CmbOut.Style := csDropDownList;
    SetLength(OutDevIds, 1);
    OutDevIds[High(OutDevIds)] := -1;
    CmbOut.Items.Add('Default System Output');
    selIdx := 0;
    idx := 1;
    while BASS_GetDeviceInfo(idx, DevInfo) do
    begin
      if (DevInfo.flags and BASS_DEVICE_ENABLED) <> 0 then
      begin
        SetLength(OutDevIds, Length(OutDevIds) + 1);
        OutDevIds[High(OutDevIds)] := idx;
        CmbOut.Items.Add(StrPas(DevInfo.Name));
        if AppConfig.OutputDevice = idx then selIdx := High(OutDevIds);
      end;
      Inc(idx);
    end;
    CmbOut.ItemIndex := selIdx;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 94, 175, 22);
      Caption := 'Microphone Input:';
    end;
    CmbIn := TComboBox.Create(H.Dlg);
    CmbIn.Parent := H.Dlg;
    CmbIn.SetBounds(205, 90, 325, 28);
    CmbIn.Style := csDropDownList;
    SetLength(InDevIds, 1);
    InDevIds[High(InDevIds)] := -1;
    CmbIn.Items.Add('Default System Microphone');
    selIdx := 0;
    idx := 0;
    while BASS_RecordGetDeviceInfo(idx, DevInfo) do
    begin
      if (DevInfo.flags and BASS_DEVICE_ENABLED) <> 0 then
      begin
        SetLength(InDevIds, Length(InDevIds) + 1);
        InDevIds[High(InDevIds)] := idx;
        CmbIn.Items.Add(StrPas(DevInfo.Name));
        if AppConfig.InputDevice = idx then selIdx := High(InDevIds);
      end;
      Inc(idx);
    end;
    CmbIn.ItemIndex := selIdx;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 132, 175, 22);
      Caption := 'Sample Rate:';
    end;
    CmbRate := TComboBox.Create(H.Dlg);
    CmbRate.Parent := H.Dlg;
    CmbRate.SetBounds(205, 128, 185, 28);
    CmbRate.Style := csDropDownList;
    CmbRate.Items.Add('44100 Hz (CD Standard)');
    CmbRate.Items.Add('48000 Hz (Studio HD)');
    if AppConfig.SampleRate = 44100 then CmbRate.ItemIndex := 0
    else
      CmbRate.ItemIndex := 1;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 174, 175, 22);
      Caption := 'Master VST2 Plugin:';
      Font.Style := [fsBold];
    end;
    H.EdVstPath := TEdit.Create(H.Dlg);
    H.EdVstPath.Parent := H.Dlg;
    H.EdVstPath.SetBounds(205, 170, 240, 28);
    H.EdVstPath.Text := AppConfig.VstPluginPath;
    H.EdVstPath.Color := $002D2D2D;
    H.EdVstPath.Font.Color := clWhite;

    BtnPickVst := MakeBtn(H.Dlg, 452, 170, 78, 28, 'Load...', $003C3C3C);
    BtnPickVst.OnClick := @H.OnPickVstClick;
    BtnEditVst := MakeBtn(H.Dlg, 205, 204, 155, 28, '🎛 Open VST Editor', $002D6EB8);
    BtnEditVst.OnClick := @H.OnOpenVstEditorClick;
    BtnClrVst := MakeBtn(H.Dlg, 368, 204, 77, 28, 'Unload', $004242B8);
    BtnClrVst.OnClick := @H.OnClearVstClick;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 250, 245, 22);
      Caption := 'Music Crossfade (sec):';
    end;
    SpnXfMusic := TSpinEdit.Create(H.Dlg);
    SpnXfMusic.Parent := H.Dlg;
    SpnXfMusic.SetBounds(285, 246, 80, 28);
    SpnXfMusic.MinValue := 0;
    SpnXfMusic.MaxValue := 15;
    SpnXfMusic.Value := AppConfig.CrossfadeMusicSec;
    SpnXfMusic.Color := $002D2D2D;
    SpnXfMusic.Font.Color := clWhite;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 286, 245, 22);
      Caption := 'Jingles / Sweepers Crossfade (sec):';
    end;
    SpnXfJingle := TSpinEdit.Create(H.Dlg);
    SpnXfJingle.Parent := H.Dlg;
    SpnXfJingle.SetBounds(285, 282, 80, 28);
    SpnXfJingle.MinValue := 0;
    SpnXfJingle.MaxValue := 10;
    SpnXfJingle.Value := AppConfig.CrossfadeJingleSec;
    SpnXfJingle.Color := $002D2D2D;
    SpnXfJingle.Font.Color := clWhite;

    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 322, 245, 22);
      Caption := 'Ads / Commercials Crossfade (sec):';
    end;
    SpnXfAds := TSpinEdit.Create(H.Dlg);
    SpnXfAds.Parent := H.Dlg;
    SpnXfAds.SetBounds(285, 318, 80, 28);
    SpnXfAds.MinValue := 0;
    SpnXfAds.MaxValue := 10;
    SpnXfAds.Value := AppConfig.CrossfadeAdsSec;
    SpnXfAds.Color := $002D2D2D;
    SpnXfAds.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(24, 358, 245, 22);
      Caption := 'Music Level on Mic/Jingle (%):';
    end;
    SpnDucking := TSpinEdit.Create(H.Dlg);
    SpnDucking.Parent := H.Dlg;
    SpnDucking.SetBounds(285, 354, 80, 28);
    SpnDucking.MinValue := 5;
    SpnDucking.MaxValue := 100;
    SpnDucking.Value := AppConfig.DuckingVolume;
    SpnDucking.Color := $002D2D2D;
    SpnDucking.Font.Color := clWhite;
    ChkCue := TCheckBox.Create(H.Dlg);
    ChkCue.Parent := H.Dlg;
    ChkCue.SetBounds(24, 398, 480, 24);
    ChkCue.Caption := 'Auto-Cue: Detect & trim silent/quiet tails at end of tracks';
    ChkCue.Checked := AppConfig.EnableAutoCue;
    ChkCue.Font.Color := $0080FF80;
    ChkComp := TCheckBox.Create(H.Dlg);
    ChkComp.Parent := H.Dlg;
    ChkComp.SetBounds(24, 428, 480, 24);
    ChkComp.Caption :=
      'Enable Built-in Broadcast Compressor (Disable if using Stereo Tool)';
    ChkComp.Checked := AppConfig.EnableCompressor;
    ChkComp.Font.Color := $0032CD32;
    BtnSave := MakeBtn(H.Dlg, 310, 495, 110, 38, 'Save & Apply', $00489E48);
    BtnSave.OnClick := @H.OnSaveClick;
    BtnCancel := MakeBtn(H.Dlg, 430, 495, 100, 38, 'Cancel', $003C3C3C);
    BtnCancel.OnClick := @H.OnCancelClick;
    if H.Dlg.ShowModal = mrOk then
    begin
      AppConfig.DriverMode := CmbDriver.ItemIndex;
      AppConfig.VstPluginPath := Trim(H.EdVstPath.Text);
      if CmbOut.ItemIndex >= 0 then AppConfig.OutputDevice := OutDevIds[CmbOut.ItemIndex];
      if CmbIn.ItemIndex >= 0 then AppConfig.InputDevice := InDevIds[CmbIn.ItemIndex];
      if CmbRate.ItemIndex = 0 then AppConfig.SampleRate := 44100
      else
        AppConfig.SampleRate := 48000;
      AppConfig.CrossfadeMusicSec := SpnXfMusic.Value;
      AppConfig.CrossfadeJingleSec := SpnXfJingle.Value;
      AppConfig.CrossfadeAdsSec := SpnXfAds.Value;
      AppConfig.EnableAutoCue := ChkCue.Checked;
      AppConfig.DuckingVolume := SpnDucking.Value;
      AppConfig.EnableCompressor := ChkComp.Checked;
      SaveSettings;
      Result := True;
    end;
  finally
    H.Dlg.Free;
    H.Free;
  end;
end;

end.
