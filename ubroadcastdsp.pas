unit uBroadcastDSP;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Windows, Forms, Controls, Graphics, Dialogs, BASS;

const
  BASS_MIXER_NONSTOP = $20000;
  BASS_MIXER_CHAN_NORAMPIN = $800000;

  BASS_WASAPI_EXCLUSIVE = 1;
  BASS_WASAPI_AUTOFORMAT = 16;

type
  TAudioDriverMode = (admStandard, admWasapiExcl, admAsio);

  TBASS_Mixer_StreamCreate = function(freq, chans, flags: DWORD): HSTREAM; stdcall;
  TBASS_Mixer_StreamAddChannel = function(handle, channel, flags: DWORD): BOOL; stdcall;
  TBASS_Mixer_ChannelRemove = function(handle: DWORD): BOOL; stdcall;

  TBASS_VST_ChannelSetDSP = function(handle: DWORD; const dllFile: pchar;
    flags: DWORD; priority: integer): DWORD; stdcall;
  TBASS_VST_ChannelRemoveDSP = function(handle, vstHandle: DWORD): BOOL; stdcall;
  TBASS_VST_EmbedEditor = function(vstHandle: DWORD; parentWindow: HWND): BOOL; stdcall;

  TWASAPIPROC = function(buffer: Pointer; length: DWORD; user: Pointer): DWORD; stdcall;
  TBASS_WASAPI_Init = function(device: integer; freq, chans, flags: DWORD;
    buffer, period: single; proc: TWASAPIPROC; user: Pointer): BOOL; stdcall;
  TBASS_WASAPI_Start = function: BOOL; stdcall;
  TBASS_WASAPI_Stop = function(reset: BOOL): BOOL; stdcall;
  TBASS_WASAPI_Free = function: BOOL; stdcall;

  TBASS_ASIO_Init = function(device: integer; flags: DWORD): BOOL; stdcall;
  TBASS_ASIO_SetRate = function(rate: double): BOOL; stdcall;
  TBASS_ASIO_ChannelEnableBASS = function(input: BOOL; channel: DWORD;
    handle: DWORD; join: BOOL): BOOL; stdcall;
  TBASS_ASIO_Start = function(buflen: DWORD; minthreads: DWORD): BOOL; stdcall;
  TBASS_ASIO_Stop = function: BOOL; stdcall;
  TBASS_ASIO_Free = function: BOOL; stdcall;

var
  MasterMixer: HSTREAM = 0;
  ActiveVstHandle: DWORD = 0;

procedure LoadBroadcastAddons;
function StartMasterEngine(DriverMode: TAudioDriverMode;
  OutDevIdx, SampleRate: integer; WinHandle: HWND): boolean;
procedure StopMasterEngine;
procedure AttachChannelToMixer(Channel: HSTREAM);
procedure DetachChannelFromMixer(Channel: HSTREAM);
function LoadVstPlugin(const VstDllPath: string): boolean;
procedure UnloadVstPlugin;
procedure OpenVstEditorWindow(AOwner: TComponent);

implementation

var
  LibMix: TLibHandle = 0;
  LibVst: TLibHandle = 0;
  LibWasapi: TLibHandle = 0;
  LibAsio: TLibHandle = 0;

  BASS_Mixer_StreamCreate: TBASS_Mixer_StreamCreate = nil;
  BASS_Mixer_StreamAddChannel: TBASS_Mixer_StreamAddChannel = nil;
  BASS_Mixer_ChannelRemove: TBASS_Mixer_ChannelRemove = nil;

  BASS_VST_ChannelSetDSP: TBASS_VST_ChannelSetDSP = nil;
  BASS_VST_ChannelRemoveDSP: TBASS_VST_ChannelRemoveDSP = nil;
  BASS_VST_EmbedEditor: TBASS_VST_EmbedEditor = nil;

  BASS_WASAPI_Init: TBASS_WASAPI_Init = nil;
  BASS_WASAPI_Start: TBASS_WASAPI_Start = nil;
  BASS_WASAPI_Stop: TBASS_WASAPI_Stop = nil;
  BASS_WASAPI_Free: TBASS_WASAPI_Free = nil;

  BASS_ASIO_Init: TBASS_ASIO_Init = nil;
  BASS_ASIO_SetRate: TBASS_ASIO_SetRate = nil;
  BASS_ASIO_ChannelEnableBASS: TBASS_ASIO_ChannelEnableBASS = nil;
  BASS_ASIO_Start: TBASS_ASIO_Start = nil;
  BASS_ASIO_Stop: TBASS_ASIO_Stop = nil;
  BASS_ASIO_Free: TBASS_ASIO_Free = nil;

  CurrentDriverMode: TAudioDriverMode = admStandard;

function WasapiCallback(buffer: Pointer; length: DWORD; user: Pointer): DWORD; stdcall;
var
  Got: DWORD;
begin
  Result := 0;
  if MasterMixer = 0 then Exit;
  Got := BASS_ChannelGetData(MasterMixer, buffer, length);
  if Got = DWORD(-1) then Got := 0;
  Result := Got;
end;

procedure LoadBroadcastAddons;
var
  AppDir: string;
begin
  AppDir := ExtractFilePath(ParamStr(0));

  BASS_PluginLoad(PChar(AppDir + 'bassflac.dll'), 0);
  BASS_PluginLoad(PChar(AppDir + 'bass_aac.dll'), 0);
  BASS_PluginLoad(PChar(AppDir + 'basswma.dll'), 0);

  if LibMix = 0 then
  begin
    LibMix := LoadLibrary(PChar(AppDir + 'bassmix.dll'));
    if LibMix <> 0 then
    begin
      Pointer(BASS_Mixer_StreamCreate) :=
        GetProcAddress(LibMix, 'BASS_Mixer_StreamCreate');
      Pointer(BASS_Mixer_StreamAddChannel) :=
        GetProcAddress(LibMix, 'BASS_Mixer_StreamAddChannel');
      Pointer(BASS_Mixer_ChannelRemove) :=
        GetProcAddress(LibMix, 'BASS_Mixer_ChannelRemove');
    end;
  end;

  if LibVst = 0 then
  begin
    LibVst := LoadLibrary(PChar(AppDir + 'bass_vst.dll'));
    if LibVst <> 0 then
    begin
      Pointer(BASS_VST_ChannelSetDSP) :=
        GetProcAddress(LibVst, 'BASS_VST_ChannelSetDSP');
      Pointer(BASS_VST_ChannelRemoveDSP) :=
        GetProcAddress(LibVst, 'BASS_VST_ChannelRemoveDSP');
      Pointer(BASS_VST_EmbedEditor) := GetProcAddress(LibVst, 'BASS_VST_EmbedEditor');
    end;
  end;

  if LibWasapi = 0 then
  begin
    LibWasapi := LoadLibrary(PChar(AppDir + 'basswasapi.dll'));
    if LibWasapi <> 0 then
    begin
      Pointer(BASS_WASAPI_Init) := GetProcAddress(LibWasapi, 'BASS_WASAPI_Init');
      Pointer(BASS_WASAPI_Start) := GetProcAddress(LibWasapi, 'BASS_WASAPI_Start');
      Pointer(BASS_WASAPI_Stop) := GetProcAddress(LibWasapi, 'BASS_WASAPI_Stop');
      Pointer(BASS_WASAPI_Free) := GetProcAddress(LibWasapi, 'BASS_WASAPI_Free');
    end;
  end;

  if LibAsio = 0 then
  begin
    LibAsio := LoadLibrary(PChar(AppDir + 'bassasio.dll'));
    if LibAsio <> 0 then
    begin
      Pointer(BASS_ASIO_Init) := GetProcAddress(LibAsio, 'BASS_ASIO_Init');
      Pointer(BASS_ASIO_SetRate) := GetProcAddress(LibAsio, 'BASS_ASIO_SetRate');
      Pointer(BASS_ASIO_ChannelEnableBASS) :=
        GetProcAddress(LibAsio, 'BASS_ASIO_ChannelEnableBASS');
      Pointer(BASS_ASIO_Start) := GetProcAddress(LibAsio, 'BASS_ASIO_Start');
      Pointer(BASS_ASIO_Stop) := GetProcAddress(LibAsio, 'BASS_ASIO_Stop');
      Pointer(BASS_ASIO_Free) := GetProcAddress(LibAsio, 'BASS_ASIO_Free');
    end;
  end;
end;

procedure StopMasterEngine;
begin
  UnloadVstPlugin;
  if MasterMixer <> 0 then
  begin
    BASS_StreamFree(MasterMixer);
    MasterMixer := 0;
  end;
  if Assigned(BASS_WASAPI_Free) then BASS_WASAPI_Free();
  if Assigned(BASS_ASIO_Free) then BASS_ASIO_Free();
  BASS_Free();
end;

function StartMasterEngine(DriverMode: TAudioDriverMode;
  OutDevIdx, SampleRate: integer; WinHandle: HWND): boolean;
var
  MixFlags: DWORD;
begin
  Result := False;
  StopMasterEngine;
  LoadBroadcastAddons;
  CurrentDriverMode := DriverMode;

  if not Assigned(BASS_Mixer_StreamCreate) then
  begin
    ShowMessage('Cannot load bassmix.dll! Make sure you copied the 64-bit version from the "x64" folder of bassmix24.zip.');
    Exit;
  end;

  // 1. WASAPI EXCLUSIVE MODE
  if (DriverMode = admWasapiExcl) and Assigned(BASS_WASAPI_Init) then
  begin
    BASS_Init(0, SampleRate, 0, WinHandle, nil);
    MixFlags := BASS_STREAM_DECODE or BASS_SAMPLE_FLOAT or BASS_MIXER_NONSTOP;
    MasterMixer := BASS_Mixer_StreamCreate(SampleRate, 2, MixFlags);
    if (MasterMixer <> 0) and BASS_WASAPI_Init(-1, SampleRate, 2,
      BASS_WASAPI_EXCLUSIVE or BASS_WASAPI_AUTOFORMAT, 0.05, 0, @WasapiCallback, nil) then
    begin
      BASS_WASAPI_Start();
      Exit(True);
    end
    else
    begin
      ShowMessage('WASAPI Exclusive failed (device in use). Falling back to Standard WASAPI.');
      StopMasterEngine;
      CurrentDriverMode := admStandard;
    end;
  end;

  // 2. ASIO MODE
  if (DriverMode = admAsio) and Assigned(BASS_ASIO_Init) then
  begin
    BASS_Init(0, SampleRate, 0, WinHandle, nil);
    MixFlags := BASS_STREAM_DECODE or BASS_SAMPLE_FLOAT or BASS_MIXER_NONSTOP;
    MasterMixer := BASS_Mixer_StreamCreate(SampleRate, 2, MixFlags);
    if (MasterMixer <> 0) and BASS_ASIO_Init(0, 0) then
    begin
      BASS_ASIO_SetRate(SampleRate);
      BASS_ASIO_ChannelEnableBASS(False, 0, MasterMixer, True);
      if BASS_ASIO_Start(0, 0) then
        Exit(True);
    end;
    ShowMessage('ASIO Driver failed or no ASIO card found. Falling back to Standard WASAPI.');
    StopMasterEngine;
    CurrentDriverMode := admStandard;
  end;

  // 3. STANDARD WASAPI / DIRECTSOUND MODE (Default)
  if not BASS_Init(OutDevIdx, SampleRate, 0, WinHandle, nil) then
  begin
    ShowMessage('Audio Output Error! Check Sound Card in Settings.');
    Exit(False);
  end;

  MixFlags := BASS_SAMPLE_FLOAT or BASS_MIXER_NONSTOP;
  MasterMixer := BASS_Mixer_StreamCreate(SampleRate, 2, MixFlags);
  if MasterMixer <> 0 then
  begin
    BASS_ChannelSetAttribute(MasterMixer, BASS_ATTRIB_FREQ, SampleRate);
    BASS_ChannelPlay(MasterMixer, False);
    Result := True;
  end;
end;

procedure AttachChannelToMixer(Channel: HSTREAM);
begin
  if (MasterMixer <> 0) and (Channel <> 0) and Assigned(BASS_Mixer_StreamAddChannel) then
  begin
    BASS_ChannelSetAttribute(Channel, BASS_ATTRIB_SRC, 3);
    BASS_Mixer_StreamAddChannel(MasterMixer, Channel, BASS_STREAM_AUTOFREE);
  end;
end;

procedure DetachChannelFromMixer(Channel: HSTREAM);
begin
  if (Channel <> 0) and Assigned(BASS_Mixer_ChannelRemove) then
    BASS_Mixer_ChannelRemove(Channel);
end;

function LoadVstPlugin(const VstDllPath: string): boolean;
begin
  Result := False;
  UnloadVstPlugin;
  if (VstDllPath = '') or (not FileExists(VstDllPath)) then Exit;
  if not Assigned(BASS_VST_ChannelSetDSP) then
  begin
    ShowMessage('Cannot load bass_vst.dll! Make sure it is the 64-bit version from the "x64" folder.');
    Exit;
  end;
  if MasterMixer = 0 then Exit;

  ActiveVstHandle := BASS_VST_ChannelSetDSP(MasterMixer,
    PChar(ansistring(VstDllPath)), 0, 1);
  Result := (ActiveVstHandle <> 0);
  if not Result then
    ShowMessage('Failed to load VST plugin! Make sure it is a 64-bit VST2 (.dll) plugin.');
end;

procedure UnloadVstPlugin;
begin
  if (ActiveVstHandle <> 0) and (MasterMixer <> 0) and
    Assigned(BASS_VST_ChannelRemoveDSP) then
  begin
    BASS_VST_ChannelRemoveDSP(MasterMixer, ActiveVstHandle);
    ActiveVstHandle := 0;
  end;
end;

procedure OpenVstEditorWindow(AOwner: TComponent);
var
  VstFrm: TForm;
begin
  if (ActiveVstHandle = 0) or (not Assigned(BASS_VST_EmbedEditor)) then
  begin
    ShowMessage('No active VST plugin loaded! Load a 64-bit VST2 plugin (.dll) first.');
    Exit;
  end;

  VstFrm := TForm.Create(AOwner);
  try
    VstFrm.Caption := 'VST Effect Processor Editor';
    VstFrm.Width := 920;
    VstFrm.Height := 620;
    VstFrm.Position := poMainFormCenter;
    VstFrm.Color := $001E1E1E;
    BASS_VST_EmbedEditor(ActiveVstHandle, VstFrm.Handle);
    VstFrm.ShowModal;
    BASS_VST_EmbedEditor(ActiveVstHandle, 0);
  finally
    VstFrm.Free;
  end;
end;

end.
