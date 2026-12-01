unit uAutomation;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, Forms, Controls, Graphics, StdCtrls, Buttons,
  ComCtrls, Spin, Dialogs, uDatabase;

type
  TMusicCategory = record
    Name: string;
    FolderPath: string;
    FileType: integer; // 0 = Music, 1 = Jingle, 2 = Ad/Time
  end;

  TSeparationRules = record
    ArtistSep: integer;
    TitleSep: integer;
    AlbumSep: integer;
    NoRepeatHours: integer;
  end;

  TEventActionType = (eaPlayFile, eaGenerateRotation, eaTimeTeller, eaAdsBlock);
  TEventInsertMode = (emAddToEnd, emPlayNext, emPlayImmediate, emReplacePlaylist);

  TScheduledEvent = record
    TimeStr: string;
    DaysMask: string;
    HourlyRepeat: boolean;
    ActionType: TEventActionType;
    InsertMode: TEventInsertMode;
    FilePath: string;
    RotationName: string;
    GenTrackCount: integer;
    LastTriggeredKey: string;
  end;

  TAutoDlgHelper = class
  public
    Dlg: TForm;
    LstCats, LstRot, LstEvents: TListView;
    EdCatName, EdCatPath, EdEvTime, EdEvPath: TEdit;
    CmbCatType, CmbProfile, CmbRotCat, CmbEvAction, CmbEvMode, CmbEvProfile: TComboBox;
    SpnArtSep, SpnTitSep, SpnAlbSep, SpnHours, SpnGenCount, SpnEvGenCount: TSpinEdit;
    ChkDays: array[1..7] of TCheckBox;
    ChkHourly: TCheckBox;
    DirDlg: TSelectDirectoryDialog;
    FileDlg: TOpenDialog;

    procedure RefreshCategoryCombos;
    procedure RefreshRotationView;
    procedure OnBrowseCatClick(Sender: TObject);
    procedure OnAddCatClick(Sender: TObject);
    procedure OnDelCatClick(Sender: TObject);
    procedure OnProfileChange(Sender: TObject);
    procedure OnSaveProfileClick(Sender: TObject);
    procedure OnAddRotClick(Sender: TObject);
    procedure OnDelRotClick(Sender: TObject);
    procedure OnSaveM3UClick(Sender: TObject);
    procedure OnGenerateClick(Sender: TObject);

    procedure OnEvActionChange(Sender: TObject);
    procedure OnBrowseEvClick(Sender: TObject);
    procedure OnAddEvClick(Sender: TObject);
    procedure OnDelEvClick(Sender: TObject);
    procedure OnCloseClick(Sender: TObject);
  end;

var
  Categories: array of TMusicCategory;
  SepRules: TSeparationRules;
  ActiveProfileName: string = 'Default';
  SavedRotation: TStringList;
  ScheduledEvents: array of TScheduledEvent;

procedure LoadCategoriesAndRotation;
procedure SaveCategoriesAndRotation;
procedure LoadScheduledEvents;
procedure SaveScheduledEvents;
procedure ScanAudioFolderRecursive(const RootDir: string; OutList: TStringList);
function GenerateRotationTracks(TrackCount: integer): TStringList;
function GenerateNamedRotationTracks(const ProfileName: string;
  TrackCount: integer): TStringList;
function ShowGeneratorDialog(AOwner: TComponent): TStringList;
procedure ShowSchedulerDialog(AOwner: TComponent);

implementation

var
  GlobalRecentArtists: TStringList;
  GlobalRecentTitles: TStringList;
  GlobalRecentAlbums: TStringList;

function FileTypeToLabel(FT: integer): string;
begin
  case FT of
    1: Result := 'Jingle';
    2: Result := 'Ad/Time';
    else
      Result := 'Music';
  end;
end;

function GetAutoIniPath: string;
var
  Dir: string;
begin
  Dir := GetAppConfigDir(False);
  if not DirectoryExists(Dir) then ForceDirectories(Dir);
  Result := IncludeTrailingPathDelimiter(Dir) + 'automation.ini';
end;

procedure LoadProfileRotation(Ini: TIniFile; const ProfName: string;
  OutList: TStringList);
var
  Cnt, i: integer;
  Val: string;
begin
  OutList.Clear;
  Cnt := Ini.ReadInteger('Profile_' + ProfName, 'Count', -1);
  if Cnt >= 0 then
  begin
    for i := 0 to Cnt - 1 do
    begin
      Val := Ini.ReadString('Profile_' + ProfName, 'Slot' + IntToStr(i), '');
      if Val <> '' then OutList.Add(Val);
    end;
  end
  else if SameText(ProfName, 'Default') then
  begin
    Cnt := Ini.ReadInteger('Rotation', 'Count', 0);
    for i := 0 to Cnt - 1 do
    begin
      Val := Ini.ReadString('Rotation', 'Slot' + IntToStr(i), '');
      if Val <> '' then OutList.Add(Val);
    end;
  end;
end;

procedure SaveProfileRotation(Ini: TIniFile; const ProfName: string;
  InList: TStringList);
var
  i: integer;
begin
  Ini.EraseSection('Profile_' + ProfName);
  Ini.WriteInteger('Profile_' + ProfName, 'Count', InList.Count);
  for i := 0 to InList.Count - 1 do
    Ini.WriteString('Profile_' + ProfName, 'Slot' + IntToStr(i), InList[i]);
end;

procedure LoadCategoriesAndRotation;
var
  Ini: TIniFile;
  Cnt, i: integer;
begin
  Ini := TIniFile.Create(GetAutoIniPath);
  try
    Cnt := Ini.ReadInteger('Categories', 'Count', 0);
    SetLength(Categories, Cnt);
    for i := 0 to Cnt - 1 do
    begin
      Categories[i].Name := Ini.ReadString('Categories', 'Name' +
        IntToStr(i), 'Category ' + IntToStr(i + 1));
      Categories[i].FolderPath := Ini.ReadString('Categories', 'Path' + IntToStr(i), '');
      Categories[i].FileType := Ini.ReadInteger('Categories', 'Type' + IntToStr(i), 0);
    end;

    SepRules.ArtistSep := Ini.ReadInteger('Rules', 'ArtistSep', 4);
    SepRules.TitleSep := Ini.ReadInteger('Rules', 'TitleSep', 8);
    SepRules.AlbumSep := Ini.ReadInteger('Rules', 'AlbumSep', 2);
    SepRules.NoRepeatHours := Ini.ReadInteger('Rules', 'NoRepeatHours', 3);

    ActiveProfileName := Ini.ReadString('Profiles', 'Active', 'Default');
    if ActiveProfileName = '' then ActiveProfileName := 'Default';
    LoadProfileRotation(Ini, ActiveProfileName, SavedRotation);
  finally
    Ini.Free;
  end;
end;

procedure SaveCategoriesAndRotation;
var
  Ini: TIniFile;
  i: integer;
begin
  Ini := TIniFile.Create(GetAutoIniPath);
  try
    Ini.EraseSection('Categories');
    Ini.WriteInteger('Categories', 'Count', Length(Categories));
    for i := 0 to High(Categories) do
    begin
      Ini.WriteString('Categories', 'Name' + IntToStr(i), Categories[i].Name);
      Ini.WriteString('Categories', 'Path' + IntToStr(i), Categories[i].FolderPath);
      Ini.WriteInteger('Categories', 'Type' + IntToStr(i), Categories[i].FileType);
    end;

    Ini.WriteInteger('Rules', 'ArtistSep', SepRules.ArtistSep);
    Ini.WriteInteger('Rules', 'TitleSep', SepRules.TitleSep);
    Ini.WriteInteger('Rules', 'AlbumSep', SepRules.AlbumSep);
    Ini.WriteInteger('Rules', 'NoRepeatHours', SepRules.NoRepeatHours);

    Ini.WriteString('Profiles', 'Active', ActiveProfileName);
    SaveProfileRotation(Ini, ActiveProfileName, SavedRotation);
  finally
    Ini.Free;
  end;
end;

procedure LoadScheduledEvents;
var
  Ini: TIniFile;
  Cnt, i: integer;
begin
  Ini := TIniFile.Create(GetAutoIniPath);
  try
    Cnt := Ini.ReadInteger('Events', 'Count', 0);
    SetLength(ScheduledEvents, Cnt);
    for i := 0 to Cnt - 1 do
    begin
      ScheduledEvents[i].TimeStr :=
        Ini.ReadString('Events', 'Time' + IntToStr(i), '12:00');
      ScheduledEvents[i].DaysMask :=
        Ini.ReadString('Events', 'Days' + IntToStr(i), '1111111');
      ScheduledEvents[i].HourlyRepeat :=
        Ini.ReadBool('Events', 'Hourly' + IntToStr(i), False);
      ScheduledEvents[i].ActionType :=
        TEventActionType(Ini.ReadInteger('Events', 'Action' + IntToStr(i), 0));
      ScheduledEvents[i].InsertMode :=
        TEventInsertMode(Ini.ReadInteger('Events', 'Mode' + IntToStr(i), 1));
      ScheduledEvents[i].FilePath := Ini.ReadString('Events', 'File' + IntToStr(i), '');
      ScheduledEvents[i].RotationName :=
        Ini.ReadString('Events', 'RotName' + IntToStr(i), 'Default');
      ScheduledEvents[i].GenTrackCount :=
        Ini.ReadInteger('Events', 'GenCnt' + IntToStr(i), 15);
      ScheduledEvents[i].LastTriggeredKey := '';
    end;
  finally
    Ini.Free;
  end;
end;

procedure SaveScheduledEvents;
var
  Ini: TIniFile;
  i: integer;
begin
  Ini := TIniFile.Create(GetAutoIniPath);
  try
    Ini.EraseSection('Events');
    Ini.WriteInteger('Events', 'Count', Length(ScheduledEvents));
    for i := 0 to High(ScheduledEvents) do
    begin
      Ini.WriteString('Events', 'Time' + IntToStr(i), ScheduledEvents[i].TimeStr);
      Ini.WriteString('Events', 'Days' + IntToStr(i), ScheduledEvents[i].DaysMask);
      Ini.WriteBool('Events', 'Hourly' + IntToStr(i), ScheduledEvents[i].HourlyRepeat);
      Ini.WriteInteger('Events', 'Action' + IntToStr(i),
        Ord(ScheduledEvents[i].ActionType));
      Ini.WriteInteger('Events', 'Mode' + IntToStr(i),
        Ord(ScheduledEvents[i].InsertMode));
      Ini.WriteString('Events', 'File' + IntToStr(i), ScheduledEvents[i].FilePath);
      Ini.WriteString('Events', 'RotName' + IntToStr(i),
        ScheduledEvents[i].RotationName);
      Ini.WriteInteger('Events', 'GenCnt' + IntToStr(i),
        ScheduledEvents[i].GenTrackCount);
    end;
  finally
    Ini.Free;
  end;
end;

procedure ScanAudioFolderRecursive(const RootDir: string; OutList: TStringList);
var
  SR: TSearchRec;
  Dir, Ext: string;
begin
  if (RootDir = '') or (not DirectoryExists(RootDir)) then Exit;
  Dir := IncludeTrailingPathDelimiter(RootDir);
  if FindFirst(Dir + '*', faAnyFile, SR) = 0 then
  begin
    try
      repeat
        if (SR.Name = '.') or (SR.Name = '..') then Continue;
        if (SR.Attr and faDirectory) <> 0 then
          ScanAudioFolderRecursive(Dir + SR.Name, OutList)
        else
        begin
          Ext := LowerCase(ExtractFileExt(SR.Name));
          if (Ext = '.mp3') or (Ext = '.wav') or (Ext = '.ogg') or
            (Ext = '.flac') or (Ext = '.m4a') or (Ext = '.aac') or (Ext = '.wma') then
            OutList.Add(Dir + SR.Name);
        end;
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
  end;
end;

procedure ShuffleStringList(SL: TStringList);
var
  i, j: integer;
begin
  for i := SL.Count - 1 downto 1 do
  begin
    j := Random(i + 1);
    if i <> j then
      SL.Exchange(i, j);
  end;
end;

function ContainsTextInHistory(Hist: TStringList; const Val: string): boolean;
var
  i: integer;
begin
  Result := False;
  if Val = '' then Exit;
  for i := 0 to Hist.Count - 1 do
    if SameText(Hist[i], Val) then Exit(True);
end;

function PickTrackForCategory(const Cat: TMusicCategory): string;
var
  Files: TStringList;
  i: integer;
  CandFile, CandArtist, CandTitle, CandAlbum: string;
  Meta: TTrackMeta;
  IsNonMusic: boolean;
begin
  Result := '';
  Files := TStringList.Create;
  try
    ScanAudioFolderRecursive(Cat.FolderPath, Files);
    if Files.Count = 0 then Exit;
    ShuffleStringList(Files);
    IsNonMusic := (Cat.FileType = 1) or (Cat.FileType = 2); // Jingle ή Ad
    // Για Jingles & Ads παρακάμπτουμε τελείως τους κανόνες Artist/Title/Album/Recent separation!
    if IsNonMusic then
    begin
      Result := Files.Strings[0];
      GetOrIndexTrack(Result, Cat.FileType);
      Exit;
    end;
    // Για Μουσική ελέγχουμε όλους τους κανόνες Separation
    for i := 0 to Files.Count - 1 do
    begin
      CandFile := Files[i];
      if WasTrackPlayedRecently(CandFile, SepRules.NoRepeatHours) then Continue;
      Meta := GetOrIndexTrack(CandFile, Cat.FileType);
      CandArtist := Meta.Artist;
      CandTitle := Meta.Title;
      CandAlbum := ExtractFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(CandFile)));
      if (SepRules.ArtistSep > 0) and ContainsTextInHistory(GlobalRecentArtists, CandArtist)
      then Continue;
      if (SepRules.TitleSep > 0) and ContainsTextInHistory(GlobalRecentTitles,
        CandTitle) then
        Continue;
      if (SepRules.AlbumSep > 0) and ContainsTextInHistory(GlobalRecentAlbums,
        CandAlbum) then
        Continue;
      Result := CandFile;
      Break;
    end;
    if Result = '' then
    begin
      for i := 0 to Files.Count - 1 do
      begin
        CandFile := Files[i];
        Meta := GetOrIndexTrack(CandFile, Cat.FileType);
        if (SepRules.ArtistSep <= 0) or
          (not ContainsTextInHistory(GlobalRecentArtists, Meta.Artist)) then
        begin
          Result := CandFile;
          Break;
        end;
      end;
    end;
    if Result = '' then
      Result := Files.Strings[0];
    Meta := GetOrIndexTrack(Result, Cat.FileType);
    if Meta.Artist <> '' then
    begin
      GlobalRecentArtists.Add(Meta.Artist);
      while GlobalRecentArtists.Count > SepRules.ArtistSep do GlobalRecentArtists.Delete(0);
    end;
    if Meta.Title <> '' then
    begin
      GlobalRecentTitles.Add(Meta.Title);
      while GlobalRecentTitles.Count > SepRules.TitleSep do GlobalRecentTitles.Delete(0);
    end;
    CandAlbum := ExtractFileName(ExcludeTrailingPathDelimiter(ExtractFilePath(Result)));
    if CandAlbum <> '' then
    begin
      GlobalRecentAlbums.Add(CandAlbum);
      while GlobalRecentAlbums.Count > SepRules.AlbumSep do GlobalRecentAlbums.Delete(0);
    end;
  finally
    Files.Free;
  end;
end;

function GenerateFromSlotList(SlotList: TStringList; TrackCount: integer): TStringList;
var
  SlotIdx, c, CatIdx: integer;
  CatName, ChosenFile: string;
begin
  Result := TStringList.Create;
  if (SlotList.Count = 0) or (Length(Categories) = 0) then Exit;
  SlotIdx := 0;
  while Result.Count < TrackCount do
  begin
    CatName := SlotList[SlotIdx mod SlotList.Count];
    CatIdx := -1;
    for c := 0 to High(Categories) do
      if SameText(Categories[c].Name, CatName) then
      begin
        CatIdx := c;
        Break;
      end;
    if CatIdx >= 0 then
    begin
      ChosenFile := PickTrackForCategory(Categories[CatIdx]);
      if ChosenFile <> '' then
        Result.Add(ChosenFile);
    end;
    Inc(SlotIdx);
    if SlotIdx > (TrackCount * 10) then Break;
  end;
end;

function GenerateRotationTracks(TrackCount: integer): TStringList;
begin
  Result := GenerateFromSlotList(SavedRotation, TrackCount);
end;

function GenerateNamedRotationTracks(const ProfileName: string;
  TrackCount: integer): TStringList;
var
  Ini: TIniFile;
  TempSlots: TStringList;
begin
  TempSlots := TStringList.Create;
  Ini := TIniFile.Create(GetAutoIniPath);
  try
    LoadProfileRotation(Ini, ProfileName, TempSlots);
    if TempSlots.Count = 0 then
      TempSlots.Assign(SavedRotation);
    Result := GenerateFromSlotList(TempSlots, TrackCount);
  finally
    Ini.Free;
    TempSlots.Free;
  end;
end;

procedure TAutoDlgHelper.RefreshCategoryCombos;
var
  i: integer;
  It: TListItem;
begin
  LstCats.Items.Clear;
  CmbRotCat.Items.Clear;
  for i := 0 to High(Categories) do
  begin
    It := LstCats.Items.Add;
    It.Caption := Categories[i].Name;
    It.SubItems.Add(FileTypeToLabel(Categories[i].FileType));
    It.SubItems.Add(Categories[i].FolderPath);
    CmbRotCat.Items.Add(Categories[i].Name);
  end;
  if CmbRotCat.Items.Count > 0 then CmbRotCat.ItemIndex := 0;
end;

procedure TAutoDlgHelper.RefreshRotationView;
var
  i: integer;
  It: TListItem;
begin
  LstRot.Items.Clear;
  for i := 0 to SavedRotation.Count - 1 do
  begin
    It := LstRot.Items.Add;
    It.Caption := IntToStr(i + 1);
    It.SubItems.Add(SavedRotation[i]);
  end;
end;

procedure TAutoDlgHelper.OnBrowseCatClick(Sender: TObject);
begin
  if DirDlg.Execute then
  begin
    EdCatPath.Text := DirDlg.FileName;
    if Trim(EdCatName.Text) = '' then
      EdCatName.Text := ExtractFileName(ExcludeTrailingPathDelimiter(DirDlg.FileName));
  end;
end;

procedure TAutoDlgHelper.OnAddCatClick(Sender: TObject);
var
  N, P: string;
  idx, FT: integer;
begin
  N := Trim(EdCatName.Text);
  P := Trim(EdCatPath.Text);
  FT := CmbCatType.ItemIndex;
  if FT < 0 then FT := 0;
  if (N = '') or (P = '') or (not DirectoryExists(P)) then
  begin
    ShowMessage('Enter a category name and select a valid folder.');
    Exit;
  end;
  idx := Length(Categories);
  SetLength(Categories, idx + 1);
  Categories[idx].Name := N;
  Categories[idx].FolderPath := P;
  Categories[idx].FileType := FT;
  EdCatName.Text := '';
  EdCatPath.Text := '';
  RefreshCategoryCombos;
end;

procedure TAutoDlgHelper.OnDelCatClick(Sender: TObject);
var
  sel, i: integer;
begin
  if LstCats.Selected = nil then Exit;
  sel := LstCats.Selected.Index;
  for i := sel to High(Categories) - 1 do Categories[i] := Categories[i + 1];
  SetLength(Categories, Length(Categories) - 1);
  RefreshCategoryCombos;
end;

procedure TAutoDlgHelper.OnProfileChange(Sender: TObject);
var
  Ini: TIniFile;
  Prof: string;
begin
  Prof := Trim(CmbProfile.Text);
  if Prof = '' then Exit;
  ActiveProfileName := Prof;
  Ini := TIniFile.Create(GetAutoIniPath);
  try
    LoadProfileRotation(Ini, ActiveProfileName, SavedRotation);
  finally
    Ini.Free;
  end;
  RefreshRotationView;
end;

procedure TAutoDlgHelper.OnSaveProfileClick(Sender: TObject);
var
  Prof: string;
begin
  Prof := Trim(CmbProfile.Text);
  if Prof = '' then Prof := 'Default';
  ActiveProfileName := Prof;
  if CmbProfile.Items.IndexOf(Prof) < 0 then
    CmbProfile.Items.Add(Prof);
  SaveCategoriesAndRotation;
  ShowMessage('Rotation Profile "' + Prof + '" saved!');
end;

procedure TAutoDlgHelper.OnAddRotClick(Sender: TObject);
begin
  if CmbRotCat.ItemIndex < 0 then Exit;
  SavedRotation.Add(CmbRotCat.Text);
  RefreshRotationView;
end;

procedure TAutoDlgHelper.OnDelRotClick(Sender: TObject);
begin
  if LstRot.Selected = nil then Exit;
  SavedRotation.Delete(LstRot.Selected.Index);
  RefreshRotationView;
end;

procedure TAutoDlgHelper.OnSaveM3UClick(Sender: TObject);
var
  SD: TSaveDialog;
  Tracks, M3U: TStringList;
  i: integer;
begin
  SepRules.ArtistSep := SpnArtSep.Value;
  SepRules.TitleSep := SpnTitSep.Value;
  SepRules.AlbumSep := SpnAlbSep.Value;
  SepRules.NoRepeatHours := SpnHours.Value;
  SaveCategoriesAndRotation;
  SD := TSaveDialog.Create(Dlg);
  try
    SD.Filter := 'M3U Playlist (.m3u)|.m3u';
    SD.DefaultExt := 'm3u';
    if SD.Execute then
    begin
      Tracks := GenerateRotationTracks(SpnGenCount.Value);
      M3U := TStringList.Create;
      try
        M3U.Add('#EXTM3U');
        for i := 0 to Tracks.Count - 1 do
          M3U.Add(Tracks[i]);
        M3U.SaveToFile(SD.FileName);
        ShowMessage(Format('Saved %d tracks to %s',
          [Tracks.Count, ExtractFileName(SD.FileName)]));
      finally
        M3U.Free;
        Tracks.Free;
      end;
    end;
  finally
    SD.Free;
  end;
end;

procedure TAutoDlgHelper.OnGenerateClick(Sender: TObject);
begin
  Dlg.ModalResult := mrOk;
end;

procedure TAutoDlgHelper.OnEvActionChange(Sender: TObject);
var
  ActIdx: integer;
begin
  ActIdx := CmbEvAction.ItemIndex;
  EdEvPath.Enabled := (ActIdx <> 1);
  CmbEvProfile.Enabled := (ActIdx = 1);
  SpnEvGenCount.Enabled := (ActIdx = 1);
end;

procedure TAutoDlgHelper.OnBrowseEvClick(Sender: TObject);
begin
  if (CmbEvAction.ItemIndex = 2) or (CmbEvAction.ItemIndex = 3) then
  begin
    if DirDlg.Execute then EdEvPath.Text := DirDlg.FileName;
  end
  else
  begin
    if FileDlg.Execute then EdEvPath.Text := FileDlg.FileName;
  end;
end;

procedure TAutoDlgHelper.OnAddEvClick(Sender: TObject);
var
  idx, d: integer;
  Mask: string;
  It: TListItem;
  ActStr: string;
begin
  idx := Length(ScheduledEvents);
  SetLength(ScheduledEvents, idx + 1);
  ScheduledEvents[idx].TimeStr := Trim(EdEvTime.Text);
  Mask := '';
  for d := 1 to 7 do if ChkDays[d].Checked then Mask := Mask + '1'
    else
      Mask := Mask + '0';
  ScheduledEvents[idx].DaysMask := Mask;
  ScheduledEvents[idx].HourlyRepeat := ChkHourly.Checked;
  ScheduledEvents[idx].ActionType := TEventActionType(CmbEvAction.ItemIndex);
  ScheduledEvents[idx].InsertMode := TEventInsertMode(CmbEvMode.ItemIndex);
  ScheduledEvents[idx].FilePath := Trim(EdEvPath.Text);
  ScheduledEvents[idx].RotationName := Trim(CmbEvProfile.Text);
  if ScheduledEvents[idx].RotationName = '' then
    ScheduledEvents[idx].RotationName := 'Default';
  ScheduledEvents[idx].GenTrackCount := SpnEvGenCount.Value;
  ScheduledEvents[idx].LastTriggeredKey := '';
  It := LstEvents.Items.Add;
  if ScheduledEvents[idx].HourlyRepeat then
    It.Caption := 'Hourly :' + Copy(ScheduledEvents[idx].TimeStr, 4, 2)
  else
    It.Caption := ScheduledEvents[idx].TimeStr;
  case ScheduledEvents[idx].ActionType of
    eaPlayFile: ActStr :=
        'Play File: ' + ExtractFileName(ScheduledEvents[idx].FilePath);
    eaGenerateRotation: ActStr :=
        Format('Profile [%s] (%d tracks)', [ScheduledEvents[idx].RotationName,
        ScheduledEvents[idx].GenTrackCount]);
    eaTimeTeller: ActStr :=
        'Time Teller (' + ExtractFileName(ExcludeTrailingPathDelimiter(
        ScheduledEvents[idx].FilePath)) + ')';
    eaAdsBlock: ActStr :=
        'Ads Block (' + ExtractFileName(ExcludeTrailingPathDelimiter(
        ScheduledEvents[idx].FilePath)) + ')';
  end;
  It.SubItems.Add(ActStr);
  It.SubItems.Add(CmbEvMode.Text);
  SaveScheduledEvents;
end;

procedure TAutoDlgHelper.OnDelEvClick(Sender: TObject);
var
  sel, i: integer;
begin
  if LstEvents.Selected = nil then Exit;
  sel := LstEvents.Selected.Index;
  for i := sel to High(ScheduledEvents) - 1 do
    ScheduledEvents[i] := ScheduledEvents[i + 1];
  SetLength(ScheduledEvents, Length(ScheduledEvents) - 1);
  LstEvents.Items.Delete(sel);
  SaveScheduledEvents;
end;

procedure TAutoDlgHelper.OnCloseClick(Sender: TObject);
begin
  Dlg.ModalResult := mrCancel;
end;

function MakeFlatBtn(AParent: TWinControl; X, Y, W, H: integer;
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

function ShowGeneratorDialog(AOwner: TComponent): TStringList;
var
  H: TAutoDlgHelper;
  Col: TListColumn;
  BtnBrowse, BtnAddCat, BtnDelCat, BtnSaveProf, BtnAddRot, BtnDelRot,
  BtnSaveM3U, BtnGen, BtnCancel: TSpeedButton;
  Ini: TIniFile;
  Secs: TStringList;
  i: integer;
  PName: string;
begin
  Result := nil;
  LoadCategoriesAndRotation;
  H := TAutoDlgHelper.Create;
  H.Dlg := TForm.Create(AOwner);
  H.DirDlg := TSelectDirectoryDialog.Create(H.Dlg);
  try
    H.Dlg.Caption := 'RadioEngine Pro - Categories, File Types & Multi-Rotation Generator';
    H.Dlg.Width := 940;
    H.Dlg.Height := 610;
    H.Dlg.Position := poMainFormCenter;
    H.Dlg.BorderStyle := bsDialog;
    H.Dlg.Color := $001E1E1E;
    H.Dlg.Font.Color := $00F2F2F2;
    H.Dlg.Font.Size := 10;
    // 1. Αριστερά: Κατηγορίες + File Type ανά Κατηγορία
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 14, 440, 22);
      Caption := '1. MUSIC / JINGLE / ADS CATEGORIES';
      Font.Style := [fsBold];
      Font.Color := $0032CD32;
    end;
    H.LstCats := TListView.Create(H.Dlg);
    H.LstCats.Parent := H.Dlg;
    H.LstCats.SetBounds(18, 40, 460, 240);
    H.LstCats.ViewStyle := vsReport;
    H.LstCats.RowSelect := True;
    H.LstCats.Color := $002D2D2D;
    H.LstCats.Font.Color := clWhite;
    Col := H.LstCats.Columns.Add;
    Col.Caption := 'Category';
    Col.Width := 135;
    Col := H.LstCats.Columns.Add;
    Col.Caption := 'File Type';
    Col.Width := 80;
    Col := H.LstCats.Columns.Add;
    Col.Caption := 'Folder Path';
    Col.Width := 230;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 290, 95, 22);
      Caption := 'Name:';
    end;
    H.EdCatName := TEdit.Create(H.Dlg);
    H.EdCatName.Parent := H.Dlg;
    H.EdCatName.SetBounds(105, 286, 175, 28);
    H.EdCatName.Color := $002D2D2D;
    H.EdCatName.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(288, 290, 45, 22);
      Caption := 'Type:';
    end;
    H.CmbCatType := TComboBox.Create(H.Dlg);
    H.CmbCatType.Parent := H.Dlg;
    H.CmbCatType.SetBounds(335, 286, 143, 28);
    H.CmbCatType.Style := csDropDownList;
    H.CmbCatType.Items.Add('Music (Song)');
    H.CmbCatType.Items.Add('Jingle / Sweeper');
    H.CmbCatType.Items.Add('Ad / Commercial');
    H.CmbCatType.ItemIndex := 0;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 326, 95, 22);
      Caption := 'Folder:';
    end;
    H.EdCatPath := TEdit.Create(H.Dlg);
    H.EdCatPath.Parent := H.Dlg;
    H.EdCatPath.SetBounds(105, 322, 285, 28);
    H.EdCatPath.Color := $002D2D2D;
    H.EdCatPath.Font.Color := clWhite;
    BtnBrowse := MakeFlatBtn(H.Dlg, 398, 322, 80, 28, 'Browse...', $003C3C3C);
    BtnBrowse.OnClick := @H.OnBrowseCatClick;
    BtnAddCat := MakeFlatBtn(H.Dlg, 18, 360, 140, 32, '+ Add Category', $00489E48);
    BtnAddCat.OnClick := @H.OnAddCatClick;
    BtnDelCat := MakeFlatBtn(H.Dlg, 166, 360, 140, 32, '✖ Remove Selected', $004242B8);
    BtnDelCat.OnClick := @H.OnDelCatClick;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 404, 460, 22);
      Caption := '2. SEPARATION RULES (Music only — Jingles & Ads bypass)';
      Font.Style := [fsBold];
      Font.Color := $0032CD32;
    end;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 434, 155, 22);
      Caption := 'Do not repeat Artist for:';
    end;
    H.SpnArtSep := TSpinEdit.Create(H.Dlg);
    H.SpnArtSep.Parent := H.Dlg;
    H.SpnArtSep.SetBounds(180, 430, 60, 28);
    H.SpnArtSep.MinValue := 0;
    H.SpnArtSep.MaxValue := 50;
    H.SpnArtSep.Value := SepRules.ArtistSep;
    H.SpnArtSep.Color := $002D2D2D;
    H.SpnArtSep.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(250, 434, 155, 22);
      Caption := 'Do not repeat Title for:';
    end;
    H.SpnTitSep := TSpinEdit.Create(H.Dlg);
    H.SpnTitSep.Parent := H.Dlg;
    H.SpnTitSep.SetBounds(412, 430, 60, 28);
    H.SpnTitSep.MinValue := 0;
    H.SpnTitSep.MaxValue := 100;
    H.SpnTitSep.Value := SepRules.TitleSep;
    H.SpnTitSep.Color := $002D2D2D;
    H.SpnTitSep.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 470, 155, 22);
      Caption := 'Do not repeat Album for:';
    end;
    H.SpnAlbSep := TSpinEdit.Create(H.Dlg);
    H.SpnAlbSep.Parent := H.Dlg;
    H.SpnAlbSep.SetBounds(180, 466, 60, 28);
    H.SpnAlbSep.MinValue := 0;
    H.SpnAlbSep.MaxValue := 30;
    H.SpnAlbSep.Value := SepRules.AlbumSep;
    H.SpnAlbSep.Color := $002D2D2D;
    H.SpnAlbSep.Font.Color := clWhite;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(250, 470, 155, 22);
      Caption := 'No repeat Track (Hours):';
    end;
    H.SpnHours := TSpinEdit.Create(H.Dlg);
    H.SpnHours.Parent := H.Dlg;
    H.SpnHours.SetBounds(412, 466, 60, 28);
    H.SpnHours.MinValue := 0;
    H.SpnHours.MaxValue := 72;
    H.SpnHours.Value := SepRules.NoRepeatHours;
    H.SpnHours.Color := $002D2D2D;
    H.SpnHours.Font.Color := clWhite;
    // 2. Δεξιά: Προφίλ Ροής & Rotation Slots
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(505, 14, 410, 22);
      Caption := '3. ROTATION PROFILE & STRUCTURE';
      Font.Style := [fsBold];
      Font.Color := $0032CD32;
    end;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(505, 44, 65, 22);
      Caption := 'Profile:';
    end;
    H.CmbProfile := TComboBox.Create(H.Dlg);
    H.CmbProfile.Parent := H.Dlg;
    H.CmbProfile.SetBounds(570, 40, 210, 28);
    H.CmbProfile.Items.Add('Default');
    H.CmbProfile.Items.Add('Morning');
    H.CmbProfile.Items.Add('Afternoon');
    H.CmbProfile.Items.Add('Night');
    Ini := TIniFile.Create(GetAutoIniPath);
    Secs := TStringList.Create;
    try
      Ini.ReadSections(Secs);
      for i := 0 to Secs.Count - 1 do
        if Pos('Profile_', Secs[i]) = 1 then
        begin
          PName := Copy(Secs[i], 9, Length(Secs[i]));
          if H.CmbProfile.Items.IndexOf(PName) < 0 then H.CmbProfile.Items.Add(PName);
        end;
    finally
      Secs.Free;
      Ini.Free;
    end;
    H.CmbProfile.Text := ActiveProfileName;
    H.CmbProfile.OnChange := @H.OnProfileChange;
    BtnSaveProf := MakeFlatBtn(H.Dlg, 788, 40, 125, 28, 'Save Profile', $002D6EB8);
    BtnSaveProf.OnClick := @H.OnSaveProfileClick;
    H.LstRot := TListView.Create(H.Dlg);
    H.LstRot.Parent := H.Dlg;
    H.LstRot.SetBounds(505, 78, 408, 250);
    H.LstRot.ViewStyle := vsReport;
    H.LstRot.RowSelect := True;
    H.LstRot.Color := $002D2D2D;
    H.LstRot.Font.Color := clWhite;
    Col := H.LstRot.Columns.Add;
    Col.Caption := 'Slot #';
    Col.Width := 70;
    Col := H.LstRot.Columns.Add;
    Col.Caption := 'Category';
    Col.Width := 320;
    H.CmbRotCat := TComboBox.Create(H.Dlg);
    H.CmbRotCat.Parent := H.Dlg;
    H.CmbRotCat.SetBounds(505, 338, 200, 28);
    H.CmbRotCat.Style := csDropDownList;
    BtnAddRot := MakeFlatBtn(H.Dlg, 712, 338, 100, 28, '+ Add Slot', $00489E48);
    BtnAddRot.OnClick := @H.OnAddRotClick;
    BtnDelRot := MakeFlatBtn(H.Dlg, 818, 338, 95, 28, '✖ Remove', $004242B8);
    BtnDelRot.OnClick := @H.OnDelRotClick;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(505, 384, 155, 22);
      Caption := 'Tracks to generate:';
    end;
    H.SpnGenCount := TSpinEdit.Create(H.Dlg);
    H.SpnGenCount.Parent := H.Dlg;
    H.SpnGenCount.SetBounds(665, 380, 75, 28);
    H.SpnGenCount.MinValue := 1;
    H.SpnGenCount.MaxValue := 500;
    H.SpnGenCount.Value := 20;
    H.SpnGenCount.Color := $002D2D2D;
    H.SpnGenCount.Font.Color := clWhite;
    BtnSaveM3U := MakeFlatBtn(H.Dlg, 750, 380, 163, 28, 'Export as .M3U', $006E4B2A);
    BtnSaveM3U.OnClick := @H.OnSaveM3UClick;
    BtnGen := MakeFlatBtn(H.Dlg, 505, 535, 275, 42, '⚡ Generate & Add to Playlist',
      $00489E48);
    BtnGen.OnClick := @H.OnGenerateClick;
    BtnCancel := MakeFlatBtn(H.Dlg, 790, 535, 123, 42, 'Close', $003C3C3C);
    BtnCancel.OnClick := @H.OnCloseClick;
    H.RefreshCategoryCombos;
    H.RefreshRotationView;
    if H.Dlg.ShowModal = mrOk then
    begin
      SepRules.ArtistSep := H.SpnArtSep.Value;
      SepRules.TitleSep := H.SpnTitSep.Value;
      SepRules.AlbumSep := H.SpnAlbSep.Value;
      SepRules.NoRepeatHours := H.SpnHours.Value;
      SaveCategoriesAndRotation;
      Result := GenerateRotationTracks(H.SpnGenCount.Value);
    end;
  finally
    H.Dlg.Free;
    H.Free;
  end;
end;

procedure ShowSchedulerDialog(AOwner: TComponent);
const
  DayNames: array[1..7] of string = ('Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun');
var
  H: TAutoDlgHelper;
  Col: TListColumn;
  BtnBrowse, BtnAddEv, BtnDelEv, BtnClose: TSpeedButton;
  i, d: integer;
  It: TListItem;
  ActStr, ModeStr, PName: string;
  Ini: TIniFile;
  Secs: TStringList;
begin
  LoadScheduledEvents;
  H := TAutoDlgHelper.Create;
  H.Dlg := TForm.Create(AOwner);
  H.FileDlg := TOpenDialog.Create(H.Dlg);
  H.FileDlg.Filter := 'Audio or M3U|.mp3;.wav;.ogg;.flac;.m4a;.aac;.wma;.m3u';
  H.DirDlg := TSelectDirectoryDialog.Create(H.Dlg);
  try
    H.Dlg.Caption := 'RadioEngine Pro - 24/7 Broadcast Event Scheduler';
    H.Dlg.Width := 820;
    H.Dlg.Height := 530;
    H.Dlg.Position := poMainFormCenter;
    H.Dlg.BorderStyle := bsDialog;
    H.Dlg.Color := $001E1E1E;
    H.Dlg.Font.Color := $00F2F2F2;
    H.Dlg.Font.Size := 10;
    H.LstEvents := TListView.Create(H.Dlg);
    H.LstEvents.Parent := H.Dlg;
    H.LstEvents.SetBounds(18, 16, 780, 210);
    H.LstEvents.ViewStyle := vsReport;
    H.LstEvents.RowSelect := True;
    H.LstEvents.Color := $002D2D2D;
    H.LstEvents.Font.Color := clWhite;
    Col := H.LstEvents.Columns.Add;
    Col.Caption := 'Time';
    Col.Width := 110;
    Col := H.LstEvents.Columns.Add;
    Col.Caption := 'Action / Event';
    Col.Width := 410;
    Col := H.LstEvents.Columns.Add;
    Col.Caption := 'Insert Mode';
    Col.Width := 230;
    for i := 0 to High(ScheduledEvents) do
    begin
      It := H.LstEvents.Items.Add;
      if ScheduledEvents[i].HourlyRepeat then
        It.Caption := 'Hourly :' + Copy(ScheduledEvents[i].TimeStr, 4, 2)
      else
        It.Caption := ScheduledEvents[i].TimeStr;
      case ScheduledEvents[i].ActionType of
        eaPlayFile: ActStr :=
            'Play File: ' + ExtractFileName(ScheduledEvents[i].FilePath);
        eaGenerateRotation: ActStr :=
            Format('Profile [%s] (%d tracks)', [ScheduledEvents[i].RotationName,
            ScheduledEvents[i].GenTrackCount]);
        eaTimeTeller: ActStr :=
            'Time Teller (' + ExtractFileName(ExcludeTrailingPathDelimiter(
            ScheduledEvents[i].FilePath)) + ')';
        eaAdsBlock: ActStr :=
            'Ads Block (' + ExtractFileName(ExcludeTrailingPathDelimiter(
            ScheduledEvents[i].FilePath)) + ')';
      end;
      case ScheduledEvents[i].InsertMode of
        emAddToEnd: ModeStr := 'Add to end of Playlist';
        emPlayNext: ModeStr := 'Insert as NEXT track';
        emPlayImmediate: ModeStr := 'Play IMMEDIATELY (Cut)';
        emReplacePlaylist: ModeStr := 'Replace Entire Playlist & Play';
      end;
      It.SubItems.Add(ActStr);
      It.SubItems.Add(ModeStr);
    end;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 240, 110, 22);
      Caption := 'Time (HH:MM):';
    end;
    H.EdEvTime := TEdit.Create(H.Dlg);
    H.EdEvTime.Parent := H.Dlg;
    H.EdEvTime.SetBounds(130, 236, 75, 28);
    H.EdEvTime.Text := '12:00';
    H.EdEvTime.Color := $002D2D2D;
    H.EdEvTime.Font.Color := clWhite;
    H.ChkHourly := TCheckBox.Create(H.Dlg);
    H.ChkHourly.Parent := H.Dlg;
    H.ChkHourly.SetBounds(220, 238, 220, 24);
    H.ChkHourly.Caption := 'Repeat every hour at :MM';
    H.ChkHourly.Font.Color := $0080FF80;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 276, 110, 22);
      Caption := 'Active Days:';
    end;
    for d := 1 to 7 do
    begin
      H.ChkDays[d] := TCheckBox.Create(H.Dlg);
      H.ChkDays[d].Parent := H.Dlg;
      H.ChkDays[d].SetBounds(130 + (d - 1) * 65, 274, 60, 24);
      H.ChkDays[d].Caption := DayNames[d];
      H.ChkDays[d].Checked := True;
    end;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 314, 110, 22);
      Caption := 'Action Type:';
    end;
    H.CmbEvAction := TComboBox.Create(H.Dlg);
    H.CmbEvAction.Parent := H.Dlg;
    H.CmbEvAction.SetBounds(130, 310, 260, 28);
    H.CmbEvAction.Style := csDropDownList;
    H.CmbEvAction.Items.Add('Play Audio File / .M3U Playlist');
    H.CmbEvAction.Items.Add('Generate Rotation Profile');
    H.CmbEvAction.Items.Add('Time Teller (Folder with 00..23.mp3)');
    H.CmbEvAction.Items.Add('Ads Block (Play all files in Folder)');
    H.CmbEvAction.ItemIndex := 0;
    H.CmbEvAction.OnChange := @H.OnEvActionChange;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(410, 314, 95, 22);
      Caption := 'Insert Mode:';
    end;
    H.CmbEvMode := TComboBox.Create(H.Dlg);
    H.CmbEvMode.Parent := H.Dlg;
    H.CmbEvMode.SetBounds(510, 310, 285, 28);
    H.CmbEvMode.Style := csDropDownList;
    H.CmbEvMode.Items.Add('Add to end of Playlist');
    H.CmbEvMode.Items.Add('Insert as NEXT track');
    H.CmbEvMode.Items.Add('Play IMMEDIATELY (Cut)');
    H.CmbEvMode.Items.Add('Replace Entire Playlist & Play');
    H.CmbEvMode.ItemIndex := 1;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 354, 110, 22);
      Caption := 'File / Folder:';
    end;
    H.EdEvPath := TEdit.Create(H.Dlg);
    H.EdEvPath.Parent := H.Dlg;
    H.EdEvPath.SetBounds(130, 350, 575, 28);
    H.EdEvPath.Color := $002D2D2D;
    H.EdEvPath.Font.Color := clWhite;
    BtnBrowse := MakeFlatBtn(H.Dlg, 712, 350, 83, 28, 'Browse...', $003C3C3C);
    BtnBrowse.OnClick := @H.OnBrowseEvClick;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(18, 392, 110, 22);
      Caption := 'Profile Name:';
    end;
    H.CmbEvProfile := TComboBox.Create(H.Dlg);
    H.CmbEvProfile.Parent := H.Dlg;
    H.CmbEvProfile.SetBounds(130, 388, 220, 28);
    H.CmbEvProfile.Items.Add('Default');
    H.CmbEvProfile.Items.Add('Morning');
    H.CmbEvProfile.Items.Add('Afternoon');
    H.CmbEvProfile.Items.Add('Night');
    Ini := TIniFile.Create(GetAutoIniPath);
    Secs := TStringList.Create;
    try
      Ini.ReadSections(Secs);
      for i := 0 to Secs.Count - 1 do
        if Pos('Profile_', Secs[i]) = 1 then
        begin
          PName := Copy(Secs[i], 9, Length(Secs[i]));
          if H.CmbEvProfile.Items.IndexOf(PName) < 0 then H.CmbEvProfile.Items.Add(PName);
        end;
    finally
      Secs.Free;
      Ini.Free;
    end;
    H.CmbEvProfile.Text := ActiveProfileName;
    H.CmbEvProfile.Enabled := False;
    with TLabel.Create(H.Dlg) do
    begin
      Parent := H.Dlg;
      SetBounds(375, 392, 125, 22);
      Caption := 'Tracks to generate:';
    end;
    H.SpnEvGenCount := TSpinEdit.Create(H.Dlg);
    H.SpnEvGenCount.Parent := H.Dlg;
    H.SpnEvGenCount.SetBounds(510, 388, 75, 28);
    H.SpnEvGenCount.MinValue := 1;
    H.SpnEvGenCount.MaxValue := 500;
    H.SpnEvGenCount.Value := 20;
    H.SpnEvGenCount.Color := $002D2D2D;
    H.SpnEvGenCount.Font.Color := clWhite;
    H.SpnEvGenCount.Enabled := False;
    BtnAddEv := MakeFlatBtn(H.Dlg, 18, 450, 175, 40, '+ Add Event', $00489E48);
    BtnAddEv.OnClick := @H.OnAddEvClick;
    BtnDelEv := MakeFlatBtn(H.Dlg, 205, 450, 175, 40, '✖ Delete Event', $004242B8);
    BtnDelEv.OnClick := @H.OnDelEvClick;
    BtnClose := MakeFlatBtn(H.Dlg, 680, 450, 118, 40, 'Save & Close', $003C3C3C);
    BtnClose.OnClick := @H.OnCloseClick;
    H.Dlg.ShowModal;
  finally
    H.Dlg.Free;
    H.Free;
  end;
end;

initialization
  Randomize;
  SavedRotation := TStringList.Create;
  GlobalRecentArtists := TStringList.Create;
  GlobalRecentTitles := TStringList.Create;
  GlobalRecentAlbums := TStringList.Create;

finalization
  SavedRotation.Free;
  GlobalRecentArtists.Free;
  GlobalRecentTitles.Free;
  GlobalRecentAlbums.Free;
end.
