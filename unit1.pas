unit Unit1;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ExtCtrls, StdCtrls,
  ComCtrls, Buttons, ShellCtrls, Menus, LCLType, DateUtils,
  BASS, uSettings, uAutomation, uDatabase, uBroadcastDSP, uBroadcast;

type
  TTrackKind = (tkMusic, tkJingle, tkAd);

  TForm1 = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
  private
    TopBar, LeftPanel, RightPanel, CenterPanel, Toolbar: TPanel;
    DeckOnAir, DeckNext, DeckMic: TPanel;
    BtnPlay, BtnPause, BtnNext, BtnPrev, BtnStopAfter: TSpeedButton;
    BtnAdd, BtnGenerator, BtnScheduler, BtnStream, BtnSaveM3U,
    BtnLoadM3U, BtnClear, BtnSettings: TSpeedButton;
    BtnMoveUp, BtnMoveDown, BtnDelTrack, BtnMicToggle: TSpeedButton;
    CartButtons: array[0..7] of TSpeedButton;
    LblOnAirTag, LblOnAirTrack, LblTimer, LblNextTag, LblNextTrack,
    LblMicStatus, LblClock, LblPlaylistDur: TLabel;
    ProgBar, VuLeft, VuRight: TProgressBar;
    TreeFolders: TShellTreeView;
    ListFiles: TShellListView;
    Playlist: TListView;
    PlaylistMenu: TPopupMenu;
    OpenDlg, JingleDlg, LoadM3UDlg: TOpenDialog;
    SaveM3UDlg: TSaveDialog;
    EngineTimer: TTimer;

    StreamActive, StreamFading, StreamJingle: HSTREAM;
    RecChannel: HRECORD;
    CurrentIndex: integer;
    ActiveTrackKind: TTrackKind;
    ActiveTrackCueOut: double;
    TotalPlaylistSeconds: double;
    IsPaused, CrossfadeTriggered, IsDucking, IsMicOn, StopAfterCurrent: boolean;

    procedure InitAudioEngine;
    procedure ApplyBuiltInDSP(Channel: HSTREAM);
    procedure BuildUI;
    function GetItemCol(Item: TListItem; ColIdx: integer): string;
    function DetectTrackKind(const FilePath: string; IsEvent: boolean): TTrackKind;
    function GetCrossfadeMsForKind(Kind: TTrackKind): cardinal;
    procedure SetSelectedTrackType(NewKind: TTrackKind);
    procedure UpdateStopAfterButton;
    procedure RefreshPlaylistVisuals;
    procedure SwapOrMoveTrack(FromIdx, ToIdx: integer);
    procedure MoveSelectedTrack(Direction: integer);
    procedure RemoveSelectedTrack;
    procedure AddTrack(const FilePath: string);
    procedure LoadM3UFile(const M3UPath: string; ReplaceExisting: boolean);
    procedure InsertTrackAt(PosIdx: integer; const FilePath: string;
      IsEvent: boolean; ExplicitType: integer = -1);
    procedure ExecuteScheduledEvent(const Ev: TScheduledEvent);
    procedure UpdateTotalDurationLabel;
    procedure PlayIndex(Idx: integer);
    procedure RefreshCartLabels;
    procedure ToggleMicrophone;
    procedure UpdateDuckingState;
    procedure CheckScheduledEvents;
    function FmtSec(Sec: double): string;
    function FmtTotalDuration(Sec: double): string;

    procedure OnFormKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure OnPlaylistKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
    procedure OnPlaylistCustomDrawItem(Sender: TCustomListView;
      Item: TListItem; State: TCustomDrawState; var DefaultDraw: boolean);
    procedure OnPlaylistDragOver(Sender, Source: TObject; X, Y: integer;
      State: TDragState; var Accept: boolean);
    procedure OnPlaylistDragDrop(Sender, Source: TObject; X, Y: integer);
    procedure OnSetTypeMusicClick(Sender: TObject);
    procedure OnSetTypeJingleClick(Sender: TObject);
    procedure OnSetTypeAdClick(Sender: TObject);
    procedure OnDrop(Sender: TObject; const FileNames: array of string);
    procedure OnAddClick(Sender: TObject);
    procedure OnClearClick(Sender: TObject);
    procedure OnSaveM3UClick(Sender: TObject);
    procedure OnLoadM3UClick(Sender: TObject);
    procedure OnGeneratorClick(Sender: TObject);
    procedure OnSchedulerClick(Sender: TObject);
    procedure OnStreamClick(Sender: TObject);
    procedure OnSettingsClick(Sender: TObject);
    procedure OnMoveUpClick(Sender: TObject);
    procedure OnMoveDownClick(Sender: TObject);
    procedure OnDelTrackClick(Sender: TObject);
    procedure OnMicClick(Sender: TObject);
    procedure OnStopAfterClick(Sender: TObject);
    procedure OnCartMouseUp(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: integer);
    procedure OnFileDblClick(Sender: TObject);
    procedure OnListDblClick(Sender: TObject);
    procedure OnPlayClick(Sender: TObject);
    procedure OnPauseClick(Sender: TObject);
    procedure OnNextClick(Sender: TObject);
    procedure OnPrevClick(Sender: TObject);
    procedure OnTick(Sender: TObject);
  end;

var
  Form1: TForm1;

implementation

{$R *.lfm}

function TForm1.GetItemCol(Item: TListItem; ColIdx: integer): string;
begin
  Result := '';
  if (Item <> nil) and (ColIdx >= 0) and (ColIdx < Item.SubItems.Count) then
    Result := Item.SubItems[ColIdx];
end;

function TForm1.FmtSec(Sec: double): string;
begin
  if Sec < 0 then Sec := 0;
  Result := Format('%.2d:%.2d', [Round(Sec) div 60, Round(Sec) mod 60]);
end;

function TForm1.FmtTotalDuration(Sec: double): string;
var
  TotalS, H, M, S: integer;
begin
  if Sec < 0 then Sec := 0;
  TotalS := Round(Sec);
  H := TotalS div 3600;
  M := (TotalS mod 3600) div 60;
  S := TotalS mod 60;
  Result := Format('%.2d:%.2d:%.2d', [H, M, S]);
end;

function TForm1.DetectTrackKind(const FilePath: string; IsEvent: boolean): TTrackKind;
var
  FName, ParentDir: string;
begin
  FName := LowerCase(ExtractFileName(FilePath));
  ParentDir := LowerCase(ExtractFileName(ExcludeTrailingPathDelimiter(
    ExtractFilePath(FilePath))));

  if (ParentDir = 'ads') or (ParentDir = 'spots') or (ParentDir = 'diafimiseis') or
    (ParentDir = 'commercials') or (ParentDir = 'time') or
    (Pos('spot_', FName) = 1) or (Pos('ad_', FName) = 1) then
    Result := tkAd
  else if (ParentDir = 'jingles') or (ParentDir = 'sweepers') or
    (ParentDir = 'simata') or (Pos('jingle', FName) = 1) or
    (Pos('sweeper', FName) = 1) or IsEvent then
    Result := tkJingle
  else
    Result := tkMusic;
end;

function TForm1.GetCrossfadeMsForKind(Kind: TTrackKind): cardinal;
begin
  case Kind of
    tkJingle: Result := AppConfig.CrossfadeJingleSec * 1000;
    tkAd: Result := AppConfig.CrossfadeAdsSec * 1000;
    else
      Result := AppConfig.CrossfadeMusicSec * 1000;
  end;
end;

procedure TForm1.UpdateStopAfterButton;
begin
  if BtnStopAfter = nil then Exit;
  if StopAfterCurrent then
  begin
    BtnStopAfter.Color := $001E5CE6;
    BtnStopAfter.Caption := '⏹ STOP' + LineEnding + 'ARMED';
  end
  else
  begin
    BtnStopAfter.Color := $002D2D2D;
    BtnStopAfter.Caption := '⏹ Stop' + LineEnding + 'After';
  end;
  RefreshPlaylistVisuals;
end;

procedure TForm1.OnStopAfterClick(Sender: TObject);
begin
  StopAfterCurrent := not StopAfterCurrent;
  UpdateStopAfterButton;
end;

procedure TForm1.SetSelectedTrackType(NewKind: TTrackKind);
var
  i: integer;
  Item: TListItem;
  CurTitle, CleanTitle, NewPrefix, FullTitle: string;
begin
  case NewKind of
    tkJingle: NewPrefix := '[JINGLE] ';
    tkAd: NewPrefix := '[AD/TIME] ';
    else
      NewPrefix := '';
  end;

  Playlist.Items.BeginUpdate;
  try
    for i := 0 to Playlist.Items.Count - 1 do
    begin
      Item := Playlist.Items[i];
      if Item.Selected and (Item.SubItems.Count >= 1) then
      begin
        CurTitle := GetItemCol(Item, 0);
        CleanTitle := CurTitle;
        if Pos('[JINGLE] ', CleanTitle) = 1 then Delete(CleanTitle, 1, 9)
        else if Pos('[AD/TIME] ', CleanTitle) = 1 then Delete(CleanTitle, 1, 10);

        FullTitle := NewPrefix + CleanTitle;
        Item.SubItems.Delete(0);
        Item.SubItems.Insert(0, FullTitle);
        UpdateTrackFileType(GetItemCol(Item, 2), Ord(NewKind));

        if i = CurrentIndex then
        begin
          ActiveTrackKind := NewKind;
          LblOnAirTrack.Caption := FullTitle;
        end;
      end;
    end;
  finally
    Playlist.Items.EndUpdate;
  end;
  RefreshPlaylistVisuals;
end;

procedure TForm1.OnSetTypeMusicClick(Sender: TObject);
begin
  SetSelectedTrackType(tkMusic);
end;

procedure TForm1.OnSetTypeJingleClick(Sender: TObject);
begin
  SetSelectedTrackType(tkJingle);
end;

procedure TForm1.OnSetTypeAdClick(Sender: TObject);
begin
  SetSelectedTrackType(tkAd);
end;

procedure TForm1.UpdateTotalDurationLabel;
begin
  if LblPlaylistDur <> nil then
    LblPlaylistDur.Caption :=
      Format('Tracks: %d | %s', [Playlist.Items.Count,
      FmtTotalDuration(TotalPlaylistSeconds)]);
end;

procedure TForm1.RefreshPlaylistVisuals;
var
  i: integer;
begin
  Playlist.Items.BeginUpdate;
  try
    for i := 0 to Playlist.Items.Count - 1 do
    begin
      if i = CurrentIndex then
        Playlist.Items[i].Caption := '▶ ' + IntToStr(i + 1)
      else
        Playlist.Items[i].Caption := IntToStr(i + 1);
    end;
  finally
    Playlist.Items.EndUpdate;
  end;
  Playlist.Invalidate;

  if StopAfterCurrent then
    LblNextTrack.Caption := '⏹ [STOP AFTER CURRENT TRACK]'
  else if (CurrentIndex >= 0) and ((CurrentIndex + 1) < Playlist.Items.Count) then
    LblNextTrack.Caption := GetItemCol(Playlist.Items[CurrentIndex + 1], 0)
  else if (CurrentIndex = -1) and (Playlist.Items.Count > 0) then
    LblNextTrack.Caption := GetItemCol(Playlist.TopItem, 0)
  else
    LblNextTrack.Caption := '-- End of Playlist --';
end;

procedure TForm1.OnPlaylistCustomDrawItem(Sender: TCustomListView;
  Item: TListItem; State: TCustomDrawState; var DefaultDraw: boolean);
begin
  if Item.Index = CurrentIndex then
  begin
    Sender.Canvas.Brush.Color := $00285E28;
    Sender.Canvas.Font.Color := clWhite;
    Sender.Canvas.Font.Style := [fsBold];
  end
  else if (Item.Index = CurrentIndex + 1) and (not StopAfterCurrent) then
  begin
    Sender.Canvas.Brush.Color := $00383828;
    Sender.Canvas.Font.Color := $0080FF80;
    Sender.Canvas.Font.Style := [];
  end
  else
  begin
    Sender.Canvas.Brush.Color := $002D2D2D;
    Sender.Canvas.Font.Color := $00F2F2F2;
    Sender.Canvas.Font.Style := [];
  end;
  DefaultDraw := True;
end;

procedure TForm1.OnPlaylistDragOver(Sender, Source: TObject; X, Y: integer;
  State: TDragState; var Accept: boolean);
begin
  Accept := (Source = Playlist) and (Playlist.Selected <> nil);
end;

procedure TForm1.SwapOrMoveTrack(FromIdx, ToIdx: integer);
var
  TmpSub: TStringList;
  TmpData: Pointer;
  Step, k: integer;
begin
  if (FromIdx < 0) or (FromIdx >= Playlist.Items.Count) then Exit;
  if (ToIdx < 0) or (ToIdx >= Playlist.Items.Count) then Exit;
  if FromIdx = ToIdx then Exit;
  TmpSub := TStringList.Create;
  Playlist.Items.BeginUpdate;
  try
    TmpSub.Assign(Playlist.Items[FromIdx].SubItems);
    TmpData := Playlist.Items[FromIdx].Data;
    if FromIdx < ToIdx then Step := 1
    else
      Step := -1;
    k := FromIdx;
    while k <> ToIdx do
    begin
      Playlist.Items[k].SubItems.Assign(Playlist.Items[k + Step].SubItems);
      Playlist.Items[k].Data := Playlist.Items[k + Step].Data;
      Inc(k, Step);
    end;
    Playlist.Items[ToIdx].SubItems.Assign(TmpSub);
    Playlist.Items[ToIdx].Data := TmpData;
    if CurrentIndex = FromIdx then
      CurrentIndex := ToIdx
    else if (FromIdx < CurrentIndex) and (ToIdx >= CurrentIndex) then
      Dec(CurrentIndex)
    else if (FromIdx > CurrentIndex) and (ToIdx <= CurrentIndex) then
      Inc(CurrentIndex);
    Playlist.ClearSelection;
    Playlist.Selected := Playlist.Items[ToIdx];
    Playlist.ItemIndex := ToIdx;
  finally
    Playlist.Items.EndUpdate;
    TmpSub.Free;
  end;
  RefreshPlaylistVisuals;
end;

procedure TForm1.OnPlaylistDragDrop(Sender, Source: TObject; X, Y: integer);
var
  DropItem: TListItem;
  FromIdx, ToIdx: integer;
begin
  if (Source <> Playlist) or (Playlist.Selected = nil) then Exit;
  FromIdx := Playlist.Selected.Index;
  DropItem := Playlist.GetItemAt(X, Y);
  if DropItem <> nil then
    ToIdx := DropItem.Index
  else
    ToIdx := Playlist.Items.Count - 1;
  SwapOrMoveTrack(FromIdx, ToIdx);
end;

procedure TForm1.MoveSelectedTrack(Direction: integer);
begin
  if Playlist.Selected = nil then Exit;
  SwapOrMoveTrack(Playlist.Selected.Index, Playlist.Selected.Index + Direction);
end;

procedure TForm1.RemoveSelectedTrack;
var
  i: integer;
  TrackSec: double;
begin
  if Playlist.SelCount = 0 then Exit;
  Playlist.Items.BeginUpdate;
  try
    for i := Playlist.Items.Count - 1 downto 0 do
    begin
      if Playlist.Items[i].Selected then
      begin
        TrackSec := PtrUInt(Playlist.Items[i].Data) / 1000.0;
        TotalPlaylistSeconds := TotalPlaylistSeconds - TrackSec;
        if TotalPlaylistSeconds < 0 then TotalPlaylistSeconds := 0;
        Playlist.Items.Delete(i);
        if i < CurrentIndex then
          Dec(CurrentIndex)
        else if i = CurrentIndex then
          CurrentIndex := -1;
      end;
    end;
  finally
    Playlist.Items.EndUpdate;
  end;
  RefreshPlaylistVisuals;
  UpdateTotalDurationLabel;
end;

procedure TForm1.InitAudioEngine;
begin
  StartMasterEngine(TAudioDriverMode(AppConfig.DriverMode),
    AppConfig.OutputDevice, AppConfig.SampleRate, Handle);
  if AppConfig.VstPluginPath <> '' then
    LoadVstPlugin(AppConfig.VstPluginPath);
  if MasterMixer <> 0 then
    ApplyBuiltInDSP(MasterMixer);
end;

procedure TForm1.ApplyBuiltInDSP(Channel: HSTREAM);
{$IFDEF WINDOWS}
  var
  fxComp: HFX;
  CompParams: BASS_DX8_COMPRESSOR;
{$ENDIF}
begin
  if Channel = 0 then Exit;
  {$IFDEF WINDOWS}
  if AppConfig.EnableCompressor then
  begin
  fxComp := BASS_ChannelSetFX(Channel, BASS_FX_DX8_COMPRESSOR, 1);
  if fxComp <> 0 then
  begin
  CompParams.fGain := 1.2;
  CompParams.fAttack := 5.0;
  CompParams.fRelease := 150.0;
  CompParams.fThreshold := -6.0;
  CompParams.fRatio := 4.0;
  CompParams.fPredelay := 2.0;
  BASS_FXSetParameters(fxComp, @CompParams);
  end;
  end;
  {$ENDIF}
end;

procedure TForm1.FormCreate(Sender: TObject);
begin
  StreamActive := 0;
  StreamFading := 0;
  StreamJingle := 0;
  RecChannel := 0;
  CurrentIndex := -1;
  TotalPlaylistSeconds := 0;
  ActiveTrackKind := tkMusic;
  ActiveTrackCueOut := 0;
  IsPaused := False;
  CrossfadeTriggered := False;
  IsDucking := False;
  IsMicOn := False;
  StopAfterCurrent := False;
  LoadSettings;
  LoadBroadcastConfig;
  LoadCategoriesAndRotation;
  LoadScheduledEvents;
  BuildUI;
  RefreshCartLabels;
  UpdateTotalDurationLabel;
  InitAudioEngine;
  InitDatabase;
  EngineTimer := TTimer.Create(Self);
  EngineTimer.Interval := 60;
  EngineTimer.OnTimer := @OnTick;
end;

procedure TForm1.FormDestroy(Sender: TObject);
begin
  StopIcecastStream;
  if RecChannel <> 0 then BASS_ChannelStop(RecChannel);
  BASS_RecordFree();
  StopMasterEngine;
  CloseDatabase;
end;

procedure TForm1.UpdateDuckingState;
var
  ShouldDuck: boolean;
  TargetVol: single;
begin
  ShouldDuck := IsMicOn or ((StreamJingle <> 0) and
    (BASS_ChannelIsActive(StreamJingle) = BASS_ACTIVE_PLAYING));
  if ShouldDuck and (not IsDucking) then
  begin
    IsDucking := True;
    if StreamActive <> 0 then
    begin
      TargetVol := AppConfig.DuckingVolume / 100.0;
      if TargetVol < 0.08 then TargetVol := 0.25;
      BASS_ChannelSlideAttribute(StreamActive, BASS_ATTRIB_VOL, TargetVol, 300);
    end;
  end
  else if (not ShouldDuck) and IsDucking then
  begin
    IsDucking := False;
    if StreamActive <> 0 then
      BASS_ChannelSlideAttribute(StreamActive, BASS_ATTRIB_VOL, 1.0, 500);
  end;
end;

procedure TForm1.ToggleMicrophone;
begin
  if not IsMicOn then
  begin
    if not BASS_RecordInit(AppConfig.InputDevice) then
    begin
      ShowMessage('Could not open selected Microphone! Check Input Device in Settings.');
      Exit;
    end;
    RecChannel := BASS_RecordStart(AppConfig.SampleRate, 2, 0, nil, nil);
    if RecChannel <> 0 then
    begin
      IsMicOn := True;
      DeckMic.Color := $002222B2;
      LblMicStatus.Caption := '● MIC ON AIR (F8)';
      LblMicStatus.Font.Color := clWhite;
      BtnMicToggle.Caption := 'MIC OFF';
      UpdateDuckingState;
    end;
  end
  else
  begin
    if RecChannel <> 0 then
    begin
      BASS_ChannelStop(RecChannel);
      RecChannel := 0;
    end;
    BASS_RecordFree();
    IsMicOn := False;
    DeckMic.Color := $002D2D2D;
    LblMicStatus.Caption := 'MIC: READY (F8)';
    LblMicStatus.Font.Color := $002D6EB8;
    BtnMicToggle.Caption := 'MIC ON (F8)';
    UpdateDuckingState;
  end;
end;

procedure TForm1.OnFormKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
begin
  if Key = VK_F8 then
  begin
    ToggleMicrophone;
    Key := 0;
  end
  else if ((ssAlt in Shift) or (ssCtrl in Shift)) and (Key = VK_A) then
  begin
    Playlist.SetFocus;
    Playlist.SelectAll;
    Key := 0;
  end
  else if (ssAlt in Shift) and (Key = VK_UP) then
  begin
    MoveSelectedTrack(-1);
    Key := 0;
  end
  else if (ssAlt in Shift) and (Key = VK_DOWN) then
  begin
    MoveSelectedTrack(1);
    Key := 0;
  end;
end;

procedure TForm1.OnPlaylistKeyDown(Sender: TObject; var Key: word; Shift: TShiftState);
begin
  if Key = VK_DELETE then
  begin
    RemoveSelectedTrack;
    Key := 0;
  end;
end;

procedure TForm1.OnMoveUpClick(Sender: TObject);
begin
  MoveSelectedTrack(-1);
end;

procedure TForm1.OnMoveDownClick(Sender: TObject);
begin
  MoveSelectedTrack(1);
end;

procedure TForm1.OnDelTrackClick(Sender: TObject);
begin
  RemoveSelectedTrack;
end;

procedure TForm1.OnMicClick(Sender: TObject);
begin
  ToggleMicrophone;
end;

procedure TForm1.RefreshCartLabels;
var
  i: integer;
begin
  for i := 0 to 7 do
  begin
    if (AppConfig.CartFiles[i] <> '') and FileExists(AppConfig.CartFiles[i]) then
      CartButtons[i].Caption := Format('[%d] %s',
        [i + 1, ChangeFileExt(ExtractFileName(AppConfig.CartFiles[i]), '')])
    else
      CartButtons[i].Caption := Format('JINGLE %d' + LineEnding + '(Right-click)', [i + 1]);
  end;
end;

procedure TForm1.OnCartMouseUp(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: integer);
var
  Slot: integer;
  JPath: string;
begin
  Slot := (Sender as TSpeedButton).Tag;
  if Button = mbRight then
  begin
    if JingleDlg.Execute then
    begin
      AppConfig.CartFiles[Slot] := JingleDlg.FileName;
      SaveSettings;
      RefreshCartLabels;
    end;
    Exit;
  end;
  JPath := AppConfig.CartFiles[Slot];
  if (JPath = '') or (not FileExists(JPath)) then Exit;
  if StreamJingle <> 0 then
  begin
    DetachChannelFromMixer(StreamJingle);
    BASS_StreamFree(StreamJingle);
    StreamJingle := 0;
  end;
  {$IFDEF WINDOWS}
  StreamJingle := BASS_StreamCreateFile(0, PWideChar(UnicodeString(JPath)), 0, 0,
  BASS_STREAM_DECODE or BASS_SAMPLE_FLOAT or BASS_UNICODE);
  {$ELSE}
  StreamJingle := BASS_StreamCreateFile(0, PChar(JPath), 0, 0,
    BASS_STREAM_DECODE or BASS_SAMPLE_FLOAT);
  {$ENDIF}
  if StreamJingle <> 0 then
  begin
    AttachChannelToMixer(StreamJingle);
    UpdateDuckingState;
  end;
end;

procedure TForm1.OnGeneratorClick(Sender: TObject);
var
  GenList: TStringList;
  i: integer;
begin
  GenList := ShowGeneratorDialog(Self);
  if GenList <> nil then
  begin
    try
      for i := 0 to GenList.Count - 1 do
        AddTrack(GenList[i]);
    finally
      GenList.Free;
    end;
  end;
end;

procedure TForm1.OnSchedulerClick(Sender: TObject);
begin
  ShowSchedulerDialog(Self);
end;

procedure TForm1.OnStreamClick(Sender: TObject);
begin
  ShowBroadcastDialog(Self);
  if IsStreamingLive then
  begin
    BtnStream.Color := $002222B2;
    BtnStream.Caption := '📡 LIVE';
  end
  else
  begin
    BtnStream.Color := $006E4B2A;
    BtnStream.Caption := '📡 Stream';
  end;
end;

procedure TForm1.OnSettingsClick(Sender: TObject);
var
  OldOut, OldRate, OldDrv: integer;
  OldComp: boolean;
begin
  OldOut := AppConfig.OutputDevice;
  OldRate := AppConfig.SampleRate;
  OldDrv := AppConfig.DriverMode;
  OldComp := AppConfig.EnableCompressor;
  if ShowSettingsDialog(Self) then
  begin
    LblNextTag.Caption := Format('NEXT (XF: %ds/%ds/%ds)',
      [AppConfig.CrossfadeMusicSec, AppConfig.CrossfadeJingleSec,
      AppConfig.CrossfadeAdsSec]);
    if (OldOut <> AppConfig.OutputDevice) or (OldRate <> AppConfig.SampleRate) or
      (OldDrv <> AppConfig.DriverMode) or (OldComp <> AppConfig.EnableCompressor) then
    begin
      StreamActive := 0;
      StreamFading := 0;
      StreamJingle := 0;
      InitAudioEngine;
    end;
    if IsDucking then
    begin
      IsDucking := False;
      UpdateDuckingState;
    end;
  end;
end;

procedure TForm1.OnSaveM3UClick(Sender: TObject);
var
  SL: TStringList;
  i: integer;
begin
  if Playlist.Items.Count = 0 then Exit;
  if SaveM3UDlg.Execute then
  begin
    SL := TStringList.Create;
    try
      SL.Add('#EXTM3U');
      for i := 0 to Playlist.Items.Count - 1 do
      begin
        SL.Add('#EXTINF:-1,' + GetItemCol(Playlist.Items[i], 0));
        SL.Add(GetItemCol(Playlist.Items[i], 2));
      end;
      SL.SaveToFile(SaveM3UDlg.FileName);
    finally
      SL.Free;
    end;
  end;
end;

procedure TForm1.LoadM3UFile(const M3UPath: string; ReplaceExisting: boolean);
var
  SL: TStringList;
  i: integer;
  Line: string;
begin
  if not FileExists(M3UPath) then Exit;
  if ReplaceExisting then
  begin
    Playlist.Items.Clear;
    CurrentIndex := -1;
    TotalPlaylistSeconds := 0;
  end;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(M3UPath);
    for i := 0 to SL.Count - 1 do
    begin
      Line := Trim(SL[i]);
      if (Line <> '') and (Line <> '#') then
        AddTrack(Line);
    end;
  finally
    SL.Free;
  end;
  RefreshPlaylistVisuals;
  UpdateTotalDurationLabel;
end;

procedure TForm1.OnLoadM3UClick(Sender: TObject);
begin
  if LoadM3UDlg.Execute then
    LoadM3UFile(LoadM3UDlg.FileName, False);
end;

procedure TForm1.AddTrack(const FilePath: string);
begin
  if LowerCase(ExtractFileExt(FilePath)) = '.m3u' then
    LoadM3UFile(FilePath, False)
  else
    InsertTrackAt(Playlist.Items.Count, FilePath, False, -1);
end;

procedure TForm1.InsertTrackAt(PosIdx: integer; const FilePath: string;
  IsEvent: boolean; ExplicitType: integer);
var
  Ext, TitleStr, TypeTag: string;
  Item: TListItem;
  Meta: TTrackMeta;
  Kind: TTrackKind;
begin
  if not FileExists(FilePath) then Exit;
  Ext := LowerCase(ExtractFileExt(FilePath));
  if (Ext <> '.mp3') and (Ext <> '.wav') and (Ext <> '.ogg') and
    (Ext <> '.flac') and (Ext <> '.m4a') and (Ext <> '.aac') and (Ext <> '.wma') then
    Exit;

  Meta := GetOrIndexTrack(FilePath, ExplicitType);
  TotalPlaylistSeconds := TotalPlaylistSeconds + Meta.Duration;

  if (PosIdx < 0) or (PosIdx > Playlist.Items.Count) then
    PosIdx := Playlist.Items.Count;

  if ExplicitType >= 0 then
    Kind := TTrackKind(ExplicitType)
  else if Meta.FileType >= 0 then
    Kind := TTrackKind(Meta.FileType)
  else
    Kind := DetectTrackKind(FilePath, IsEvent);

  case Kind of
    tkJingle: TypeTag := '[JINGLE] ';
    tkAd: TypeTag := '[AD/TIME] ';
    else
      TypeTag := '';
  end;

  Item := Playlist.Items.Insert(PosIdx);
  Item.Data := Pointer(PtrUInt(Round(Meta.Duration * 1000)));
  TitleStr := TypeTag + Meta.DisplayName;

  Item.SubItems.Add(TitleStr);
  Item.SubItems.Add(FmtSec(Meta.Duration));
  Item.SubItems.Add(FilePath);

  if (CurrentIndex >= 0) and (PosIdx <= CurrentIndex) then
    Inc(CurrentIndex);

  RefreshPlaylistVisuals;
  UpdateTotalDurationLabel;
end;

procedure TForm1.ExecuteScheduledEvent(const Ev: TScheduledEvent);
var
  GenList, AdsList: TStringList;
  i, InsPos: integer;
  HourFile: string;
begin
  if Ev.InsertMode = emReplacePlaylist then
  begin
    Playlist.Items.Clear;
    CurrentIndex := -1;
    TotalPlaylistSeconds := 0;
    UpdateTotalDurationLabel;
  end;

  InsPos := CurrentIndex + 1;
  if (InsPos < 0) or (InsPos > Playlist.Items.Count) then InsPos := Playlist.Items.Count;

  case Ev.ActionType of
    eaGenerateRotation:
    begin
      GenList := GenerateNamedRotationTracks(Ev.RotationName, Ev.GenTrackCount);
      try
        for i := 0 to GenList.Count - 1 do
          InsertTrackAt(InsPos + i, GenList[i], False, -1);
      finally
        GenList.Free;
      end;
    end;

    eaTimeTeller:
    begin
      HourFile := IncludeTrailingPathDelimiter(Ev.FilePath) +
        FormatDateTime('hh', Now) + '.mp3';
      if not FileExists(HourFile) then
        HourFile := IncludeTrailingPathDelimiter(Ev.FilePath) +
          FormatDateTime('hh', Now) + '.wav';
      if FileExists(HourFile) then
        InsertTrackAt(InsPos, HourFile, True, Ord(tkAd));
    end;

    eaAdsBlock:
    begin
      AdsList := TStringList.Create;
      try
        ScanAudioFolderRecursive(Ev.FilePath, AdsList);
        AdsList.Sort;
        for i := 0 to AdsList.Count - 1 do
          InsertTrackAt(InsPos + i, AdsList[i], True, Ord(tkAd));
      finally
        AdsList.Free;
      end;
    end;

    eaPlayFile:
    begin
      if LowerCase(ExtractFileExt(Ev.FilePath)) = '.m3u' then
        LoadM3UFile(Ev.FilePath, Ev.InsertMode = emReplacePlaylist)
      else
        InsertTrackAt(InsPos, Ev.FilePath, True, -1);
    end;
  end;

  if (Ev.InsertMode in [emPlayImmediate, emReplacePlaylist]) and
    (Playlist.Items.Count > 0) then
  begin
    if CurrentIndex >= 0 then PlayIndex(CurrentIndex + 1)
    else
      PlayIndex(0);
  end;
end;

procedure TForm1.CheckScheduledEvents;
var
  NowHM, NowMin, TodayKey: string;
  DayIdx, i: integer;
  TimeMatch, DayMatch: boolean;
begin
  NowHM := FormatDateTime('hh:nn', Now);
  NowMin := Copy(NowHM, 4, 2);
  TodayKey := FormatDateTime('yyyy-mm-dd hh:nn', Now);
  DayIdx := DayOfTheWeek(Now);

  for i := 0 to High(ScheduledEvents) do
  begin
    DayMatch := (Length(ScheduledEvents[i].DaysMask) >= DayIdx) and
      (ScheduledEvents[i].DaysMask[DayIdx] = '1');
    if ScheduledEvents[i].HourlyRepeat then
      TimeMatch := (Copy(ScheduledEvents[i].TimeStr, 4, 2) = NowMin)
    else
      TimeMatch := (ScheduledEvents[i].TimeStr = NowHM);

    if DayMatch and TimeMatch and (ScheduledEvents[i].LastTriggeredKey <> TodayKey) then
    begin
      ScheduledEvents[i].LastTriggeredKey := TodayKey;
      ExecuteScheduledEvent(ScheduledEvents[i]);
    end;
  end;
end;

procedure TForm1.PlayIndex(Idx: integer);
var
  Path, TitleCol, KindTag, CleanTitle: string;
  FadeMs: cardinal;
  TargetVol: single;
  Meta: TTrackMeta;
begin
  if (Idx < 0) or (Idx >= Playlist.Items.Count) then Exit;
  Path := GetItemCol(Playlist.Items[Idx], 2);
  TitleCol := GetItemCol(Playlist.Items[Idx], 0);

  FadeMs := GetCrossfadeMsForKind(ActiveTrackKind);

  if StreamActive <> 0 then
  begin
    if StreamFading <> 0 then
    begin
      DetachChannelFromMixer(StreamFading);
      BASS_StreamFree(StreamFading);
    end;
    StreamFading := StreamActive;
    if FadeMs > 0 then
      BASS_ChannelSlideAttribute(StreamFading, BASS_ATTRIB_VOL, 0.0, FadeMs)
    else
    begin
      DetachChannelFromMixer(StreamFading);
      BASS_StreamFree(StreamFading);
      StreamFading := 0;
    end;
  end;

  {$IFDEF WINDOWS}
  StreamActive := BASS_StreamCreateFile(0, PWideChar(UnicodeString(Path)), 0, 0,
    BASS_STREAM_DECODE or BASS_SAMPLE_FLOAT or BASS_UNICODE);
  {$ELSE}
  StreamActive := BASS_StreamCreateFile(0, PChar(Path), 0, 0,
    BASS_STREAM_DECODE or BASS_SAMPLE_FLOAT);
  {$ENDIF}

  if StreamActive = 0 then
  begin
    CurrentIndex := Idx;
    RefreshPlaylistVisuals;
    if (Idx + 1) < Playlist.Items.Count then
      PlayIndex(Idx + 1);
    Exit;
  end;

  CleanTitle := TitleCol;
  if Pos('[AD/TIME] ', TitleCol) = 1 then
  begin
    ActiveTrackKind := tkAd;
    KindTag := 'AD/TIME';
    Delete(CleanTitle, 1, 10);
  end
  else if Pos('[JINGLE] ', TitleCol) = 1 then
  begin
    ActiveTrackKind := tkJingle;
    KindTag := 'JINGLE';
    Delete(CleanTitle, 1, 9);
  end
  else
  begin
    ActiveTrackKind := DetectTrackKind(Path, False);
    KindTag := 'MUSIC';
  end;

  Meta := GetOrIndexTrack(Path, -1);
  if AppConfig.EnableAutoCue and (Meta.CueOutSec > 3.0) then
    ActiveTrackCueOut := Meta.CueOutSec
  else
    ActiveTrackCueOut := Meta.Duration;

  IncrementPlayCount(Path);
  UpdateLiveMetadataAndLogs(CleanTitle, KindTag, FmtSec(Meta.Duration));

  if IsMicOn or ((StreamJingle <> 0) and (BASS_ChannelIsActive(StreamJingle) =
    BASS_ACTIVE_PLAYING)) then
  begin
    IsDucking := True;
    TargetVol := AppConfig.DuckingVolume / 100.0;
    if TargetVol < 0.08 then TargetVol := 0.25;
    BASS_ChannelSetAttribute(StreamActive, BASS_ATTRIB_VOL, TargetVol);
  end
  else
  begin
    IsDucking := False;
    BASS_ChannelSetAttribute(StreamActive, BASS_ATTRIB_VOL, 1.0);
  end;

  AttachChannelToMixer(StreamActive);

  CurrentIndex := Idx;
  IsPaused := False;
  CrossfadeTriggered := False;

  LblOnAirTag.Caption := '● ON AIR';
  LblOnAirTrack.Caption := TitleCol;
  Playlist.ClearSelection;
  Playlist.ItemIndex := Idx;
  Playlist.Items[Idx].MakeVisible(False);
  RefreshPlaylistVisuals;
end;

procedure TForm1.OnTick(Sender: TObject);
var
  PosS, EffectiveEndS, RemS, XfSec: double;
  Level: DWORD;
  L, R: word;
begin
  LblClock.Caption := FormatDateTime('hh:nn:ss', Now);
  CheckScheduledEvents;

  if (StreamJingle <> 0) and (BASS_ChannelIsActive(StreamJingle) =
    BASS_ACTIVE_STOPPED) then
    StreamJingle := 0;

  UpdateDuckingState;

  if MasterMixer <> 0 then
  begin
    Level := BASS_ChannelGetLevel(MasterMixer);
    L := Level and $FFFF;
    R := Level shr 16;
    VuLeft.Position := Round((L / 32768.0) * 100);
    VuRight.Position := Round((R / 32768.0) * 100);
  end;

  if (StreamActive = 0) or IsPaused then Exit;

  if (StreamFading <> 0) and (BASS_ChannelIsActive(StreamFading) =
    BASS_ACTIVE_STOPPED) then
  begin
    DetachChannelFromMixer(StreamFading);
    BASS_StreamFree(StreamFading);
    StreamFading := 0;
  end;

  PosS := BASS_ChannelBytes2Seconds(StreamActive,
    BASS_ChannelGetPosition(StreamActive, BASS_POS_BYTE));
  if ActiveTrackCueOut > 0 then
    EffectiveEndS := ActiveTrackCueOut
  else
    EffectiveEndS := BASS_ChannelBytes2Seconds(StreamActive,
      BASS_ChannelGetLength(StreamActive, BASS_POS_BYTE));

  RemS := EffectiveEndS - PosS;
  LblTimer.Caption := '-' + FmtSec(RemS);
  if EffectiveEndS > 0 then ProgBar.Position := Round((PosS / EffectiveEndS) * 100);

  if StopAfterCurrent then
  begin
    if RemS <= 0.15 then
    begin
      DetachChannelFromMixer(StreamActive);
      BASS_StreamFree(StreamActive);
      StreamActive := 0;
      StopAfterCurrent := False;
      UpdateStopAfterButton;
      LblOnAirTag.Caption := '⏹ STOPPED';
      LblTimer.Caption := '-00:00';
      ProgBar.Position := 0;
    end;
    Exit;
  end;

  XfSec := GetCrossfadeMsForKind(ActiveTrackKind) / 1000.0;
  if (RemS <= XfSec) and (not CrossfadeTriggered) then
  begin
    CrossfadeTriggered := True;
    if (CurrentIndex + 1) < Playlist.Items.Count then PlayIndex(CurrentIndex + 1);
  end;
end;

procedure TForm1.OnDrop(Sender: TObject; const FileNames: array of string);
var
  i: integer;
begin
  for i := 0 to High(FileNames) do AddTrack(FileNames[i]);
end;

procedure TForm1.OnAddClick(Sender: TObject);
var
  i: integer;
begin
  if OpenDlg.Execute then
    for i := 0 to OpenDlg.Files.Count - 1 do AddTrack(OpenDlg.Files[i]);
end;

procedure TForm1.OnClearClick(Sender: TObject);
begin
  Playlist.Items.Clear;
  CurrentIndex := -1;
  TotalPlaylistSeconds := 0;
  LblNextTrack.Caption := '-- Empty --';
  UpdateTotalDurationLabel;
end;

procedure TForm1.OnFileDblClick(Sender: TObject);
begin
  if ListFiles.Selected <> nil then
    AddTrack(ListFiles.GetPathFromItem(ListFiles.Selected));
end;

procedure TForm1.OnListDblClick(Sender: TObject);
begin
  if Playlist.Selected <> nil then PlayIndex(Playlist.Selected.Index);
end;

procedure TForm1.OnPlayClick(Sender: TObject);
begin
  if IsPaused and (StreamActive <> 0) then
  begin
    AttachChannelToMixer(StreamActive);
    IsPaused := False;
    LblOnAirTag.Caption := '● ON AIR';
  end
  else if Playlist.Selected <> nil then PlayIndex(Playlist.Selected.Index)
  else if Playlist.Items.Count > 0 then PlayIndex(0);
end;

procedure TForm1.OnPauseClick(Sender: TObject);
begin
  if StreamActive = 0 then Exit;
  if not IsPaused then
  begin
    DetachChannelFromMixer(StreamActive);
    IsPaused := True;
    LblOnAirTag.Caption := '❚❚ PAUSED';
  end
  else
  begin
    AttachChannelToMixer(StreamActive);
    IsPaused := False;
    LblOnAirTag.Caption := '● ON AIR';
  end;
end;

procedure TForm1.OnNextClick(Sender: TObject);
begin
  if (CurrentIndex + 1) < Playlist.Items.Count then PlayIndex(CurrentIndex + 1);
end;

procedure TForm1.OnPrevClick(Sender: TObject);
begin
  if (CurrentIndex - 1) >= 0 then PlayIndex(CurrentIndex - 1);
end;

procedure TForm1.BuildUI;
var
  Col: TListColumn;
  i: integer;
  MItem: TMenuItem;
begin
  Caption := 'RadioEngine Pro (Cross-Platform RAS)';
  Width := 1380;
  Height := 800;
  Position := poScreenCenter;
  Color := $00181818;
  Font.Name := 'default';
  Font.Color := $00F2F2F2;
  Font.Size := 10;
  AllowDropFiles := True;
  OnDropFiles := @OnDrop;
  KeyPreview := True;
  OnKeyDown := @OnFormKeyDown;
  OpenDlg := TOpenDialog.Create(Self);
  OpenDlg.Filter := 'Audio|.mp3;.wav;.ogg;.flac;.m4a;.aac;*.wma';
  OpenDlg.Options := [ofAllowMultiSelect, ofFileMustExist];
  JingleDlg := TOpenDialog.Create(Self);
  JingleDlg.Filter := 'Jingle Audio|.mp3;.wav;.ogg;.flac;.m4a;.aac;*.wma';
  JingleDlg.Options := [ofFileMustExist];
  SaveM3UDlg := TSaveDialog.Create(Self);
  SaveM3UDlg.Filter := 'M3U Playlist (.m3u)|.m3u';
  SaveM3UDlg.DefaultExt := 'm3u';
  LoadM3UDlg := TOpenDialog.Create(Self);
  LoadM3UDlg.Filter := 'M3U Playlist (.m3u)|.m3u';
  LoadM3UDlg.Options := [ofFileMustExist];
  PlaylistMenu := TPopupMenu.Create(Self);
  MItem := TMenuItem.Create(PlaylistMenu);
  MItem.Caption := 'Set File Type: Music (Song)';
  MItem.OnClick := @OnSetTypeMusicClick;
  PlaylistMenu.Items.Add(MItem);
  MItem := TMenuItem.Create(PlaylistMenu);
  MItem.Caption := 'Set File Type: Jingle / Sweeper (No Metadata)';
  MItem.OnClick := @OnSetTypeJingleClick;
  PlaylistMenu.Items.Add(MItem);
  MItem := TMenuItem.Create(PlaylistMenu);
  MItem.Caption := 'Set File Type: Ad / Commercial / Time (No Metadata)';
  MItem.OnClick := @OnSetTypeAdClick;
  PlaylistMenu.Items.Add(MItem);
  TopBar := TPanel.Create(Self);
  TopBar.Parent := Self;
  TopBar.Align := alTop;
  TopBar.Height := 115;
  TopBar.ParentColor := False;
  TopBar.Color := $00222222;
  TopBar.BevelOuter := bvNone;
  BtnPlay := TSpeedButton.Create(TopBar);
  BtnPlay.Parent := TopBar;
  BtnPlay.SetBounds(12, 16, 62, 56);
  BtnPlay.Caption := '▶ PLAY';
  BtnPlay.Flat := True;
  BtnPlay.Transparent := False;
  BtnPlay.Color := $00489E48;
  BtnPlay.Font.Color := clWhite;
  BtnPlay.OnClick := @OnPlayClick;
  BtnPause := TSpeedButton.Create(TopBar);
  BtnPause.Parent := TopBar;
  BtnPause.SetBounds(78, 16, 66, 56);
  BtnPause.Caption := '❚❚ PAUSE';
  BtnPause.Flat := True;
  BtnPause.Transparent := False;
  BtnPause.Color := $002D2D2D;
  BtnPause.Font.Color := clWhite;
  BtnPause.OnClick := @OnPauseClick;
  BtnPrev := TSpeedButton.Create(TopBar);
  BtnPrev.Parent := TopBar;
  BtnPrev.SetBounds(148, 16, 44, 56);
  BtnPrev.Caption := '|◀';
  BtnPrev.Flat := True;
  BtnPrev.Transparent := False;
  BtnPrev.Color := $002D2D2D;
  BtnPrev.Font.Color := clWhite;
  BtnPrev.OnClick := @OnPrevClick;
  BtnNext := TSpeedButton.Create(TopBar);
  BtnNext.Parent := TopBar;
  BtnNext.SetBounds(196, 16, 44, 56);
  BtnNext.Caption := '▶|';
  BtnNext.Flat := True;
  BtnNext.Transparent := False;
  BtnNext.Color := $002D2D2D;
  BtnNext.Font.Color := clWhite;
  BtnNext.OnClick := @OnNextClick;
  BtnStopAfter := TSpeedButton.Create(TopBar);
  BtnStopAfter.Parent := TopBar;
  BtnStopAfter.SetBounds(244, 16, 56, 56);
  BtnStopAfter.Caption := '⏹ Stop' + LineEnding + 'After';
  BtnStopAfter.Flat := True;
  BtnStopAfter.Transparent := False;
  BtnStopAfter.Color := $002D2D2D;
  BtnStopAfter.Font.Color := clWhite;
  BtnStopAfter.Font.Size := 8;
  BtnStopAfter.OnClick := @OnStopAfterClick;
  ProgBar := TProgressBar.Create(TopBar);
  ProgBar.Parent := TopBar;
  ProgBar.SetBounds(12, 84, 288, 14);
  DeckOnAir := TPanel.Create(TopBar);
  DeckOnAir.Parent := TopBar;
  DeckOnAir.SetBounds(310, 14, 370, 86);
  DeckOnAir.ParentColor := False;
  DeckOnAir.Color := $004242B8;
  DeckOnAir.BevelOuter := bvNone;
  LblOnAirTag := TLabel.Create(DeckOnAir);
  LblOnAirTag.Parent := DeckOnAir;
  LblOnAirTag.SetBounds(12, 8, 120, 18);
  LblOnAirTag.Caption := '● ON AIR';
  LblOnAirTag.Font.Color := clWhite;
  LblTimer := TLabel.Create(DeckOnAir);
  LblTimer.Parent := DeckOnAir;
  LblTimer.SetBounds(245, 6, 115, 28);
  LblTimer.Caption := '-00:00';
  LblTimer.Font.Size := 16;
  LblTimer.Font.Color := clWhite;
  LblOnAirTrack := TLabel.Create(DeckOnAir);
  LblOnAirTrack.Parent := DeckOnAir;
  LblOnAirTrack.SetBounds(12, 42, 345, 28);
  LblOnAirTrack.Caption := 'Drag MP3s or click Generator...';
  LblOnAirTrack.Font.Size := 12;
  LblOnAirTrack.Font.Color := clWhite;
  DeckNext := TPanel.Create(TopBar);
  DeckNext.Parent := TopBar;
  DeckNext.SetBounds(692, 14, 320, 86);
  DeckNext.ParentColor := False;
  DeckNext.Color := $00489E48;
  DeckNext.BevelOuter := bvNone;
  LblNextTag := TLabel.Create(DeckNext);
  LblNextTag.Parent := DeckNext;
  LblNextTag.SetBounds(12, 8, 260, 18);
  LblNextTag.Caption := Format('NEXT (XF: %ds/%ds/%ds)',
    [AppConfig.CrossfadeMusicSec, AppConfig.CrossfadeJingleSec, AppConfig.CrossfadeAdsSec]);
  LblNextTag.Font.Color := clWhite;
  LblNextTrack := TLabel.Create(DeckNext);
  LblNextTrack.Parent := DeckNext;
  LblNextTrack.SetBounds(12, 42, 295, 28);
  LblNextTrack.Caption := '-- Empty --';
  LblNextTrack.Font.Size := 12;
  LblNextTrack.Font.Color := clWhite;
  DeckMic := TPanel.Create(TopBar);
  DeckMic.Parent := TopBar;
  DeckMic.SetBounds(1024, 14, 336, 86);
  DeckMic.ParentColor := False;
  DeckMic.Color := $002D2D2D;
  DeckMic.BevelOuter := bvNone;
  with TLabel.Create(DeckMic) do
  begin
    Parent := DeckMic;
    SetBounds(12, 6, 130, 16);
    Caption := 'MASTER LEVEL (L/R)';
    Font.Size := 8;
    Font.Color := $009E9E9E;
  end;
  LblClock := TLabel.Create(DeckMic);
  LblClock.Parent := DeckMic;
  LblClock.SetBounds(235, 4, 90, 18);
  LblClock.Caption := '00:00:00';
  LblClock.Font.Style := [fsBold];
  LblClock.Font.Color := $0032CD32;
  VuLeft := TProgressBar.Create(DeckMic);
  VuLeft.Parent := DeckMic;
  VuLeft.SetBounds(12, 24, 310, 11);
  VuRight := TProgressBar.Create(DeckMic);
  VuRight.Parent := DeckMic;
  VuRight.SetBounds(12, 39, 310, 11);
  LblMicStatus := TLabel.Create(DeckMic);
  LblMicStatus.Parent := DeckMic;
  LblMicStatus.SetBounds(12, 58, 195, 22);
  LblMicStatus.Caption := 'MIC: READY (F8)';
  LblMicStatus.Font.Color := $002D6EB8;
  LblMicStatus.Font.Style := [fsBold];
  BtnMicToggle := TSpeedButton.Create(DeckMic);
  BtnMicToggle.Parent := DeckMic;
  BtnMicToggle.SetBounds(215, 55, 107, 25);
  BtnMicToggle.Caption := 'MIC ON (F8)';
  BtnMicToggle.Flat := True;
  BtnMicToggle.Transparent := False;
  BtnMicToggle.Color := $002D6EB8;
  BtnMicToggle.Font.Color := clWhite;
  BtnMicToggle.OnClick := @OnMicClick;
  LeftPanel := TPanel.Create(Self);
  LeftPanel.Parent := Self;
  LeftPanel.Align := alLeft;
  LeftPanel.Width := 250;
  LeftPanel.ParentColor := False;
  LeftPanel.Color := $00222222;
  LeftPanel.BevelOuter := bvNone;
  TreeFolders := TShellTreeView.Create(LeftPanel);
  TreeFolders.Parent := LeftPanel;
  TreeFolders.Align := alTop;
  TreeFolders.Height := 260;
  TreeFolders.Color := $002D2D2D;
  TreeFolders.Font.Color := $00F2F2F2;
  ListFiles := TShellListView.Create(LeftPanel);
  ListFiles.Parent := LeftPanel;
  ListFiles.Align := alClient;
  ListFiles.Color := $00222222;
  ListFiles.Font.Color := $00F2F2F2;
  ListFiles.Mask := '.mp3;.wav;.ogg;.flac;.m4a;.aac;*.wma';
  ListFiles.OnDblClick := @OnFileDblClick;
  TreeFolders.ShellListView := ListFiles;
  RightPanel := TPanel.Create(Self);
  RightPanel.Parent := Self;
  RightPanel.Align := alRight;
  RightPanel.Width := 275;
  RightPanel.ParentColor := False;
  RightPanel.Color := $00222222;
  RightPanel.BevelOuter := bvNone;
  with TLabel.Create(RightPanel) do
  begin
    Parent := RightPanel;
    SetBounds(14, 10, 250, 20);
    Caption := 'CART WALL (Right-click = Assign)';
    Font.Color := $009E9E9E;
    Font.Size := 9;
  end;
  for i := 0 to 7 do
  begin
    CartButtons[i] := TSpeedButton.Create(RightPanel);
    CartButtons[i].Parent := RightPanel;
    CartButtons[i].Tag := i;
    CartButtons[i].SetBounds(10 + (i mod 2) * 130, 36 + (i div 2) * 68, 122, 58);
    CartButtons[i].Flat := True;
    CartButtons[i].Transparent := False;
    CartButtons[i].Color := $006E4B2A;
    CartButtons[i].Font.Color := clWhite;
    CartButtons[i].OnMouseUp := @OnCartMouseUp;
  end;
  CenterPanel := TPanel.Create(Self);
  CenterPanel.Parent := Self;
  CenterPanel.Align := alClient;
  CenterPanel.ParentColor := False;
  CenterPanel.Color := $00181818;
  CenterPanel.BevelOuter := bvNone;
  Toolbar := TPanel.Create(CenterPanel);
  Toolbar.Parent := CenterPanel;
  Toolbar.Align := alTop;
  Toolbar.Height := 42;
  Toolbar.ParentColor := False;
  Toolbar.Color := $00222222;
  Toolbar.BevelOuter := bvNone;
  BtnAdd := TSpeedButton.Create(Toolbar);
  BtnAdd.Parent := Toolbar;
  BtnAdd.SetBounds(4, 6, 56, 30);
  BtnAdd.Caption := '+ Add';
  BtnAdd.Flat := True;
  BtnAdd.Transparent := False;
  BtnAdd.Color := $00A85A00;
  BtnAdd.Font.Color := clWhite;
  BtnAdd.OnClick := @OnAddClick;
  BtnGenerator := TSpeedButton.Create(Toolbar);
  BtnGenerator.Parent := Toolbar;
  BtnGenerator.SetBounds(64, 6, 84, 30);
  BtnGenerator.Caption := '⚡ Generator';
  BtnGenerator.Flat := True;
  BtnGenerator.Transparent := False;
  BtnGenerator.Color := $00487A3E;
  BtnGenerator.Font.Color := clWhite;
  BtnGenerator.OnClick := @OnGeneratorClick;
  BtnScheduler := TSpeedButton.Create(Toolbar);
  BtnScheduler.Parent := Toolbar;
  BtnScheduler.SetBounds(152, 6, 84, 30);
  BtnScheduler.Caption := '🕒 Scheduler';
  BtnScheduler.Flat := True;
  BtnScheduler.Transparent := False;
  BtnScheduler.Color := $002D6EB8;
  BtnScheduler.Font.Color := clWhite;
  BtnScheduler.OnClick := @OnSchedulerClick;
  BtnStream := TSpeedButton.Create(Toolbar);
  BtnStream.Parent := Toolbar;
  BtnStream.SetBounds(240, 6, 74, 30);
  BtnStream.Caption := '📡 Stream';
  BtnStream.Flat := True;
  BtnStream.Transparent := False;
  BtnStream.Color := $006E4B2A;
  BtnStream.Font.Color := clWhite;
  BtnStream.OnClick := @OnStreamClick;
  BtnMoveUp := TSpeedButton.Create(Toolbar);
  BtnMoveUp.Parent := Toolbar;
  BtnMoveUp.SetBounds(318, 6, 44, 30);
  BtnMoveUp.Caption := '▲ Up';
  BtnMoveUp.Flat := True;
  BtnMoveUp.Transparent := False;
  BtnMoveUp.Color := $003C3C3C;
  BtnMoveUp.Font.Color := clWhite;
  BtnMoveUp.OnClick := @OnMoveUpClick;
  BtnMoveDown := TSpeedButton.Create(Toolbar);
  BtnMoveDown.Parent := Toolbar;
  BtnMoveDown.SetBounds(366, 6, 56, 30);
  BtnMoveDown.Caption := '▼ Down';
  BtnMoveDown.Flat := True;
  BtnMoveDown.Transparent := False;
  BtnMoveDown.Color := $003C3C3C;
  BtnMoveDown.Font.Color := clWhite;
  BtnMoveDown.OnClick := @OnMoveDownClick;
  BtnDelTrack := TSpeedButton.Create(Toolbar);
  BtnDelTrack.Parent := Toolbar;
  BtnDelTrack.SetBounds(426, 6, 44, 30);
  BtnDelTrack.Caption := '✖ Del';
  BtnDelTrack.Flat := True;
  BtnDelTrack.Transparent := False;
  BtnDelTrack.Color := $004242B8;
  BtnDelTrack.Font.Color := clWhite;
  BtnDelTrack.OnClick := @OnDelTrackClick;
  BtnSaveM3U := TSpeedButton.Create(Toolbar);
  BtnSaveM3U.Parent := Toolbar;
  BtnSaveM3U.SetBounds(474, 6, 44, 30);
  BtnSaveM3U.Caption := 'Save';
  BtnSaveM3U.Flat := True;
  BtnSaveM3U.Transparent := False;
  BtnSaveM3U.Color := $002D2D2D;
  BtnSaveM3U.Font.Color := clWhite;
  BtnSaveM3U.OnClick := @OnSaveM3UClick;
  BtnLoadM3U := TSpeedButton.Create(Toolbar);
  BtnLoadM3U.Parent := Toolbar;
  BtnLoadM3U.SetBounds(522, 6, 44, 30);
  BtnLoadM3U.Caption := 'Load';
  BtnLoadM3U.Flat := True;
  BtnLoadM3U.Transparent := False;
  BtnLoadM3U.Color := $002D2D2D;
  BtnLoadM3U.Font.Color := clWhite;
  BtnLoadM3U.OnClick := @OnLoadM3UClick;
  BtnClear := TSpeedButton.Create(Toolbar);
  BtnClear.Parent := Toolbar;
  BtnClear.SetBounds(570, 6, 44, 30);
  BtnClear.Caption := 'Clear';
  BtnClear.Flat := True;
  BtnClear.Transparent := False;
  BtnClear.Color := $002D2D2D;
  BtnClear.Font.Color := clWhite;
  BtnClear.OnClick := @OnClearClick;
  BtnSettings := TSpeedButton.Create(Toolbar);
  BtnSettings.Parent := Toolbar;
  BtnSettings.SetBounds(618, 6, 74, 30);
  BtnSettings.Caption := '⚙ Settings';
  BtnSettings.Flat := True;
  BtnSettings.Transparent := False;
  BtnSettings.Color := $003C3C3C;
  BtnSettings.Font.Color := clWhite;
  BtnSettings.OnClick := @OnSettingsClick;
  LblPlaylistDur := TLabel.Create(Toolbar);
  LblPlaylistDur.Parent := Toolbar;
  LblPlaylistDur.SetBounds(698, 12, 155, 22);
  LblPlaylistDur.Caption := 'Tracks: 0 | 00:00:00';
  LblPlaylistDur.Font.Color := $0032CD32;
  LblPlaylistDur.Font.Style := [fsBold];
  LblPlaylistDur.Font.Size := 9;
  Playlist := TListView.Create(CenterPanel);
  Playlist.Parent := CenterPanel;
  Playlist.Align := alClient;
  Playlist.ViewStyle := vsReport;
  Playlist.RowSelect := True;
  Playlist.MultiSelect := True;
  Playlist.Color := $002D2D2D;
  Playlist.Font.Color := $00F2F2F2;
  Playlist.PopupMenu := PlaylistMenu;
  Playlist.DragMode := dmAutomatic;
  Playlist.OnDragOver := @OnPlaylistDragOver;
  Playlist.OnDragDrop := @OnPlaylistDragDrop;
  Playlist.OnDblClick := @OnListDblClick;
  Playlist.OnKeyDown := @OnPlaylistKeyDown;
  Playlist.OnCustomDrawItem := @OnPlaylistCustomDrawItem;
  Col := Playlist.Columns.Add;
  Col.Caption := 'Status';
  Col.Width := 55;
  Col := Playlist.Columns.Add;
  Col.Caption := 'Artist - Title';
  Col.Width := 420;
  Col := Playlist.Columns.Add;
  Col.Caption := 'Duration';
  Col.Width := 85;
  Col := Playlist.Columns.Add;
  Col.Caption := 'File Path';
  Col.Width := 200;
end;

end.
