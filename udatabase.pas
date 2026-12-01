unit uDatabase;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SQLDB, SQLite3Conn, DateUtils, LConvEncoding, BASS;

type
  TTrackMeta = record
    FilePath: string;
    Artist: string;
    Title: string;
    DisplayName: string;
    Duration: double;
    CueOutSec: double;
    FileType: integer; // -1 = Auto, 0 = Music, 1 = Jingle, 2 = Ad/Time
    PlayCount: integer;
  end;

procedure InitDatabase;
procedure CloseDatabase;
function ExtractTagsFromFile(const FilePath: string): TTrackMeta;
function GetOrIndexTrack(const FilePath: string;
  DefaultFileType: integer = -1): TTrackMeta;
procedure UpdateTrackFileType(const FilePath: string; NewFileType: integer);
procedure IncrementPlayCount(const FilePath: string);
function WasTrackPlayedRecently(const FilePath: string; MinHoursAgo: integer): boolean;

implementation

const
  BASS_TAG_ID3V2 = 1;
  BASS_TAG_OGG = 2;
  BASS_TAG_MP4 = 7;

var
  DBConn: TSQLite3Connection;
  DBTrans: TSQLTransaction;
  DBReady: boolean = False;

function GetDbFilePath: string;
var
  Dir: string;
begin
  Dir := GetAppConfigDir(False);
  if not DirectoryExists(Dir) then
    ForceDirectories(Dir);
  Result := IncludeTrailingPathDelimiter(Dir) + 'radiolibrary.db';
end;

function SmartToUTF8(const RawStr: rawbytestring): string;
var
  S: string;
  i: integer;
  IsValidUTF8: boolean;
begin
  Result := '';
  if RawStr = '' then Exit;
  S := string(RawStr);
  IsValidUTF8 := True;
  i := 1;
  while i <= Length(S) do
  begin
    if Ord(S[i]) < $80 then
      Inc(i)
    else if (Ord(S[i]) and $E0) = $C0 then
    begin
      if (i + 1 <= Length(S)) and ((Ord(S[i + 1]) and $C0) = $80) then Inc(i, 2)
      else
      begin
        IsValidUTF8 := False;
        Break;
      end;
    end
    else if (Ord(S[i]) and $F0) = $E0 then
    begin
      if (i + 2 <= Length(S)) and ((Ord(S[i + 1]) and $C0) = $80) and
        ((Ord(S[i + 2]) and $C0) = $80) then Inc(i, 3)
      else
      begin
        IsValidUTF8 := False;
        Break;
      end;
    end
    else
    begin
      IsValidUTF8 := False;
      Break;
    end;
  end;

  if IsValidUTF8 then
    Result := Trim(S)
  else
    Result := Trim(CP1253ToUTF8(S));
end;

procedure InitDatabase;
var
  Q: TSQLQuery;
  HasCueCol, HasTypeCol: boolean;
  ColName: string;
begin
  if DBReady then Exit;
  try
    DBConn := TSQLite3Connection.Create(nil);
    DBTrans := TSQLTransaction.Create(nil);
    DBConn.DatabaseName := GetDbFilePath;
    DBConn.Transaction := DBTrans;
    DBConn.Open;
    DBTrans.Active := True;

    Q := TSQLQuery.Create(nil);
    try
      Q.DataBase := DBConn;
      Q.Transaction := DBTrans;
      Q.SQL.Text :=
        'CREATE TABLE IF NOT EXISTS tracks (' +
        '  id INTEGER PRIMARY KEY AUTOINCREMENT,' + '  filepath TEXT UNIQUE,' +
        '  artist TEXT,' + '  title TEXT,' + '  duration REAL,' +
        '  cue_out REAL DEFAULT 0,' + '  file_type INTEGER DEFAULT -1,' +
        '  play_count INTEGER DEFAULT 0,' + '  last_played TEXT' + ');';
      Q.ExecSQL;
      DBTrans.CommitRetaining;

      HasCueCol := False;
      HasTypeCol := False;
      Q.SQL.Text := 'PRAGMA table_info(tracks);';
      Q.Open;
      while not Q.EOF do
      begin
        ColName := Q.FieldByName('name').AsString;
        if SameText(ColName, 'cue_out') then HasCueCol := True;
        if SameText(ColName, 'file_type') then HasTypeCol := True;
        Q.Next;
      end;
      Q.Close;

      if not HasCueCol then
      begin
        Q.SQL.Text := 'ALTER TABLE tracks ADD COLUMN cue_out REAL DEFAULT 0;';
        Q.ExecSQL;
        DBTrans.CommitRetaining;
      end;

      if not HasTypeCol then
      begin
        Q.SQL.Text := 'ALTER TABLE tracks ADD COLUMN file_type INTEGER DEFAULT -1;';
        Q.ExecSQL;
        DBTrans.CommitRetaining;
      end;

      DBReady := True;
    finally
      Q.Free;
    end;
  except
    DBReady := False;
  end;
end;

procedure CloseDatabase;
begin
  if not DBReady then Exit;
  try
    if DBTrans.Active then DBTrans.Commit;
    DBConn.Close;
  except
  end;
  FreeAndNil(DBTrans);
  FreeAndNil(DBConn);
  DBReady := False;
end;

function DecodeID3TextFrame(P: pbyte; FrameSize: integer): string;
var
  Encoding: byte;
  RawAnsi: rawbytestring;
  WStr: unicodestring;
  WLen, i: integer;
  B0, B1: byte;
  BigEndian: boolean;
begin
  Result := '';
  if FrameSize <= 1 then Exit;
  Encoding := P^;
  Inc(P);
  Dec(FrameSize);

  if Encoding = 0 then
  begin
    SetString(RawAnsi, pansichar(P), FrameSize);
    Result := SmartToUTF8(RawAnsi);
  end
  else if Encoding = 3 then
  begin
    SetString(RawAnsi, pansichar(P), FrameSize);
    Result := Trim(string(RawAnsi));
  end
  else if (Encoding = 1) or (Encoding = 2) then
  begin
    BigEndian := (Encoding = 2);
    if FrameSize >= 2 then
    begin
      B0 := P^;
      B1 := (P + 1)^;
      if (B0 = $FF) and (B1 = $FE) then
      begin
        BigEndian := False;
        Inc(P, 2);
        Dec(FrameSize, 2);
      end
      else if (B0 = $FE) and (B1 = $FF) then
      begin
        BigEndian := True;
        Inc(P, 2);
        Dec(FrameSize, 2);
      end;
    end;
    WLen := FrameSize div 2;
    SetLength(WStr, WLen);
    for i := 1 to WLen do
    begin
      B0 := P^;
      B1 := (P + 1)^;
      if BigEndian then
        WStr[i] := widechar((B0 shl 8) or B1)
      else
        WStr[i] := widechar(B0 or (B1 shl 8));
      Inc(P, 2);
    end;
    Result := Trim(UTF8Encode(WStr));
  end;
  Result := StringReplace(Result, #0, '', [rfReplaceAll]);
end;

function ReadID3v2Tag(Chan: HSTREAM; out Artist, Title: string): boolean;
var
  P: pbyte;
  VerMajor: byte;
  TagSize, PosOffset, FrameSize: integer;
  FrameID: string;
begin
  Result := False;
  Artist := '';
  Title := '';
  P := pbyte(BASS_ChannelGetTags(Chan, BASS_TAG_ID3V2));
  if P = nil then Exit;
  if (Chr(P^) <> 'I') or (Chr((P + 1)^) <> 'D') or (Chr((P + 2)^) <> '3') then Exit;

  VerMajor := (P + 3)^;
  TagSize := (((P + 6)^ and $7F) shl 21) or (((P + 7)^ and $7F) shl 14) or
    (((P + 8)^ and $7F) shl 7) or ((P + 9)^ and $7F);
  PosOffset := 10;

  while (PosOffset + 10) <= (TagSize + 10) do
  begin
    if (P + PosOffset)^ = 0 then Break;
    SetString(FrameID, pansichar(P + PosOffset), 4);
    if VerMajor >= 4 then
      FrameSize := (((P + PosOffset + 4)^ and $7F) shl 21) or
        (((P + PosOffset + 5)^ and $7F) shl 14) or
        (((P + PosOffset + 6)^ and $7F) shl 7) or
        ((P + PosOffset + 7)^ and $7F)
    else
      FrameSize := ((P + PosOffset + 4)^ shl 24) or ((P + PosOffset + 5)^ shl 16) or
        ((P + PosOffset + 6)^ shl 8) or (P + PosOffset + 7)^;

    if (FrameSize <= 0) or (PosOffset + 10 + FrameSize > TagSize + 10) then Break;

    if FrameID = 'TPE1' then
      Artist := DecodeID3TextFrame(P + PosOffset + 10, FrameSize)
    else if FrameID = 'TIT2' then
      Title := DecodeID3TextFrame(P + PosOffset + 10, FrameSize);

    if (Artist <> '') and (Title <> '') then Break;
    Inc(PosOffset, 10 + FrameSize);
  end;
  Result := (Artist <> '') or (Title <> '');
end;

function ReadID3v1Tag(Chan: HSTREAM; out Artist, Title: string): boolean;
type
  TID3v1 = packed record
    Tag: array[0..2] of ansichar;
    Title: array[0..29] of ansichar;
    Artist: array[0..29] of ansichar;
    Album: array[0..29] of ansichar;
    Year: array[0..3] of ansichar;
    Comment: array[0..29] of ansichar;
    Genre: byte;
  end;
  PID3v1 = ^TID3v1;
var
  P: PID3v1;
begin
  Result := False;
  Artist := '';
  Title := '';
  P := PID3v1(BASS_ChannelGetTags(Chan, BASS_TAG_ID3));
  if (P <> nil) and (P^.Tag = 'TAG') then
  begin
    Title := SmartToUTF8(P^.Title);
    Artist := SmartToUTF8(P^.Artist);
    Result := (Artist <> '') or (Title <> '');
  end;
end;

function ReadOggOrMp4Tags(Chan: HSTREAM; TagType: DWORD;
  out Artist, Title: string): boolean;
var
  P: pansichar;
  Line, Key, Val: string;
  EqPos: integer;
begin
  Result := False;
  Artist := '';
  Title := '';
  P := BASS_ChannelGetTags(Chan, TagType);
  if P = nil then Exit;

  while P^ <> #0 do
  begin
    Line := SmartToUTF8(P);
    EqPos := Pos('=', Line);
    if EqPos > 1 then
    begin
      Key := UpperCase(Trim(Copy(Line, 1, EqPos - 1)));
      Val := Trim(Copy(Line, EqPos + 1, Length(Line)));
      if (Key = 'ARTIST') or (Key = '©ART') or (Key = 'ALBUMARTIST') then
      begin
        if Artist = '' then Artist := Val;
      end
      else if (Key = 'TITLE') or (Key = '©NAM') then
        Title := Val;
    end;
    Inc(P, Length(string(P)) + 1);
  end;
  Result := (Artist <> '') or (Title <> '');
end;

function ReadFlacNativeTags(const FilePath: string; out Artist, Title: string): boolean;
var
  FS: TFileStream;
  Magic: array[0..3] of ansichar;
  B0, B1, B2, B3, BlockType: byte;
  IsLast: boolean;
  BlockLen, VendorLen, CommentCount, ItemLen, i: cardinal;
  EqPos: integer;
  RawStr: rawbytestring;
  Line, Key, Val: string;
begin
  Result := False;
  Artist := '';
  Title := '';
  if not FileExists(FilePath) then Exit;
  try
    FS := TFileStream.Create(FilePath, fmOpenRead or fmShareDenyNone);
    try
      if FS.Read(Magic, 4) <> 4 then Exit;
      if Magic <> 'fLaC' then Exit;

      repeat
        if FS.Read(B0, 1) <> 1 then Break;
        if FS.Read(B1, 1) <> 1 then Break;
        if FS.Read(B2, 1) <> 1 then Break;
        if FS.Read(B3, 1) <> 1 then Break;

        IsLast := (B0 and $80) <> 0;
        BlockType := B0 and $7F;
        BlockLen := (cardinal(B1) shl 16) or (cardinal(B2) shl 8) or cardinal(B3);

        if BlockType = 4 then
        begin
          VendorLen := 0;
          if FS.Read(VendorLen, 4) = 4 then
          begin
            FS.Seek(VendorLen, soFromCurrent);
            CommentCount := 0;
            if FS.Read(CommentCount, 4) = 4 then
            begin
              for i := 1 to CommentCount do
              begin
                ItemLen := 0;
                if FS.Read(ItemLen, 4) <> 4 then Break;
                if (ItemLen > 0) and (ItemLen < 65536) then
                begin
                  SetLength(RawStr, ItemLen);
                  FS.Read(RawStr, ItemLen);
                  Line := SmartToUTF8(RawStr);
                  EqPos := Pos('=', Line);
                  if EqPos > 1 then
                  begin
                    Key := UpperCase(Trim(Copy(Line, 1, EqPos - 1)));
                    Val := Trim(Copy(Line, EqPos + 1, Length(Line)));
                    if (Key = 'ARTIST') and (Artist = '') then Artist := Val
                    else if (Key = 'TITLE') and (Title = '') then Title := Val;
                  end;
                end;
              end;
            end;
          end;
          Break;
        end
        else
          FS.Seek(BlockLen, soFromCurrent);
      until IsLast;
    finally
      FS.Free;
    end;
  except
  end;
  Result := (Artist <> '') or (Title <> '');
end;

function DetectAudioEndSec(Chan: HSTREAM; TotalDur: double): double;
var
  ScanStartSec, CurSec: double;
  StartByte: QWORD;
  Level: DWORD;
  L, R, Peak: word;
begin
  Result := TotalDur;
  if TotalDur <= 8.0 then Exit;
  ScanStartSec := TotalDur - 25.0;
  if ScanStartSec < 0 then ScanStartSec := 0;
  StartByte := BASS_ChannelSeconds2Bytes(Chan, ScanStartSec);
  if not BASS_ChannelSetPosition(Chan, StartByte, BASS_POS_BYTE) then Exit;
  while BASS_ChannelIsActive(Chan) = BASS_ACTIVE_PLAYING do
  begin
    Level := BASS_ChannelGetLevel(Chan);
    L := Level and $FFFF;
    R := Level shr 16;
    if L > R then Peak := L
    else
      Peak := R;
    if Peak > 650 then
    begin
      CurSec := BASS_ChannelBytes2Seconds(Chan,
        BASS_ChannelGetPosition(Chan, BASS_POS_BYTE));
      if CurSec > 0 then
        Result := CurSec + 0.35;
    end;
  end;
  if Result > TotalDur then Result := TotalDur;
  if Result < (TotalDur - 25.0) then Result := TotalDur;
end;

function ExtractTagsFromFile(const FilePath: string): TTrackMeta;
var
  Chan: HSTREAM;
  BaseName, Ext: string;
  DashPos: integer;
begin
  Result.FilePath := FilePath;
  Result.Artist := '';
  Result.Title := '';
  Result.Duration := 0;
  Result.CueOutSec := 0;
  Result.FileType := -1;
  Result.PlayCount := 0;
  Ext := LowerCase(ExtractFileExt(FilePath));
  if Ext = '.flac' then
    ReadFlacNativeTags(FilePath, Result.Artist, Result.Title);
  {$IFDEF WINDOWS}
                Chan := BASS_StreamCreateFile(0, PWideChar(UnicodeString(FilePath)), 0, 0, BASS_STREAM_DECODE or BASS_UNICODE);
  {$ELSE}
  Chan := BASS_StreamCreateFile(0, PChar(FilePath), 0,
    0, BASS_STREAM_DECODE);
  {$ENDIF}
  if Chan <> 0 then
  begin
    Result.Duration :=
      BASS_ChannelBytes2Seconds(Chan, BASS_ChannelGetLength(Chan, BASS_POS_BYTE));
    if (Result.Artist = '') and (Result.Title = '') then
    begin
      if not ReadID3v2Tag(Chan, Result.Artist, Result.Title) then
        if not ReadOggOrMp4Tags(Chan, BASS_TAG_MP4, Result.Artist,
          Result.Title) then
          if not ReadOggOrMp4Tags(Chan, BASS_TAG_OGG, Result.Artist,
            Result.Title) then
            ReadID3v1Tag(Chan, Result.Artist, Result.Title);
    end;
    Result.CueOutSec := DetectAudioEndSec(Chan, Result.Duration);
    BASS_StreamFree(Chan);
  end;
  if (Result.Artist = '') and (Result.Title = '') then
  begin
    BaseName := ChangeFileExt(ExtractFileName(FilePath), '');
    DashPos := Pos('-', BaseName);
    if DashPos > 1 then
    begin
      Result.Artist := Trim(Copy(BaseName, 1, DashPos - 1));
      Result.Title := Trim(Copy(BaseName, DashPos + 1, Length(BaseName)));
    end
    else
      Result.Title := BaseName;
  end;
  if (Result.Artist <> '') and (Result.Title <> '') then
    Result.DisplayName := Result.Artist + ' - ' + Result.Title
  else if Result.Title <> '' then
    Result.DisplayName := Result.Title
  else
    Result.DisplayName := ChangeFileExt(ExtractFileName(FilePath), '');
end;

function GetOrIndexTrack(const FilePath: string; DefaultFileType: integer): TTrackMeta;
var
  Q: TSQLQuery;
begin
  if not DBReady then
  begin
    Result := ExtractTagsFromFile(FilePath);
    Result.FileType := DefaultFileType;
    Exit;
  end;
  Q := TSQLQuery.Create(nil);
  try
    Q.DataBase := DBConn;
    Q.Transaction := DBTrans;
    Q.SQL.Text :=
      'SELECT artist, title, duration, cue_out, file_type, play_count FROM tracks WHERE filepath = :fp';
    Q.ParamByName('fp').AsString := FilePath;
    Q.Open;
    if not Q.EOF then
    begin
      Result.FilePath := FilePath;
      Result.Artist := Q.FieldByName('artist').AsString;
      Result.Title := Q.FieldByName('title').AsString;
      Result.Duration := Q.FieldByName('duration').AsFloat;
      Result.CueOutSec := Q.FieldByName('cue_out').AsFloat;
      if Result.CueOutSec <= 0 then Result.CueOutSec := Result.Duration;
      Result.FileType := Q.FieldByName('file_type').AsInteger;
      Result.PlayCount := Q.FieldByName('play_count').AsInteger;
      if (DefaultFileType >= 0) and (Result.FileType <> DefaultFileType) then
      begin
        Result.FileType := DefaultFileType;
        Q.Close;
        UpdateTrackFileType(FilePath, DefaultFileType);
      end;
      if (Result.Artist <> '') and (Result.Title <> '') then
        Result.DisplayName := Result.Artist + ' - ' + Result.Title
      else if Result.Title <> '' then
        Result.DisplayName := Result.Title
      else
        Result.DisplayName := ChangeFileExt(ExtractFileName(FilePath), '');
      Exit;
    end;
    Q.Close;
    Result := ExtractTagsFromFile(FilePath);
    Result.FileType := DefaultFileType;
    Q.SQL.Text :=
      'INSERT OR IGNORE INTO tracks (filepath, artist, title, duration, cue_out, file_type, play_count) '
      +
      'VALUES (:fp, :ar, :ti, :du, :co, :ft, 0)';
    Q.ParamByName('fp').AsString := FilePath;
    Q.ParamByName('ar').AsString := Result.Artist;
    Q.ParamByName('ti').AsString := Result.Title;
    Q.ParamByName('du').AsFloat := Result.Duration;
    Q.ParamByName('co').AsFloat := Result.CueOutSec;
    Q.ParamByName('ft').AsInteger := Result.FileType;
    Q.ExecSQL;
    DBTrans.CommitRetaining;
  finally
    Q.Free;
  end;
end;

procedure UpdateTrackFileType(const FilePath: string; NewFileType: integer);
var
  Q: TSQLQuery;
begin
  if not DBReady then Exit;
  Q := TSQLQuery.Create(nil);
  try
    Q.DataBase := DBConn;
    Q.Transaction := DBTrans;
    Q.SQL.Text := 'UPDATE tracks SET file_type = :ft WHERE filepath = :fp';
    Q.ParamByName('ft').AsInteger := NewFileType;
    Q.ParamByName('fp').AsString := FilePath;
    Q.ExecSQL;
    DBTrans.CommitRetaining;
  finally
    Q.Free;
  end;
end;

procedure IncrementPlayCount(const FilePath: string);
var
  Q: TSQLQuery;
begin
  if not DBReady then Exit;
  Q := TSQLQuery.Create(nil);
  try
    Q.DataBase := DBConn;
    Q.Transaction := DBTrans;
    Q.SQL.Text :=
      'UPDATE tracks SET play_count = play_count + 1, last_played = :lp WHERE filepath = :fp';
    Q.ParamByName('lp').AsString :=
      FormatDateTime('yyyy-mm-dd hh:nn:ss', Now);
    Q.ParamByName('fp').AsString := FilePath;
    Q.ExecSQL;
    DBTrans.CommitRetaining;
  finally
    Q.Free;
  end;
end;

function WasTrackPlayedRecently(const FilePath: string; MinHoursAgo: integer): boolean;
var
  Q: TSQLQuery;
  LastStr: string;
  LastDT: TDateTime;
  FS: TFormatSettings;
begin
  Result := False;
  if (not DBReady) or (MinHoursAgo <= 0) then Exit;
  Q := TSQLQuery.Create(nil);
  try
    Q.DataBase := DBConn;
    Q.Transaction := DBTrans;
    Q.SQL.Text := 'SELECT last_played FROM tracks WHERE filepath = :fp';
    Q.ParamByName('fp').AsString := FilePath;
    Q.Open;
    if not Q.EOF then
    begin
      LastStr := Trim(Q.FieldByName('last_played').AsString);
      if LastStr <> '' then
      begin
        FS := DefaultFormatSettings;
        FS.DateSeparator := '-';
        FS.TimeSeparator := ':';
        FS.ShortDateFormat := 'yyyy-mm-dd';
        FS.LongTimeFormat := 'hh:nn:ss';
        if TryStrToDateTime(LastStr, LastDT, FS) then
          Result := HoursBetween(Now, LastDT) < MinHoursAgo;
      end;
    end;
  finally
    Q.Free;
  end;
end;

end.
