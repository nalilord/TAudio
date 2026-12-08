unit TAudio.Endpoint;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}

{
  Windows endpoint controls: mute and volume of an audio device (a microphone,
  speakers), as the Windows sound settings show them.

  A device is named, never kept by its endpoint ID (IDs change with driver and
  Windows updates): every call looks it up again among the active devices of
  the flow. The exact friendly name ("Microphone (HyperX QuadCast 2 S)") wins;
  otherwise a part of it, when only one device has that part. An unknown or
  ambiguous name fails and names the devices there are.

  Any thread; each call initialises COM for itself (multithreaded).
}

interface

uses
{$IFDEF FPC}
  SysUtils;
{$ELSE}
  System.SysUtils;
{$ENDIF}

type
  TAudioEndpointFlow = (aefRender, aefCapture);

  TAudioEndpoint = record
    // The active devices' friendly names.
    class function Names(AFlow: TAudioEndpointFlow; out ANames: TArray<string>; out AError: string): Boolean; static;
    // The friendly name AName resolves to.
    class function Resolve(const AName: string; AFlow: TAudioEndpointFlow; out AFriendlyName: string;
      out AError: string): Boolean; static;
    class function GetMute(const AName: string; AFlow: TAudioEndpointFlow; out AMuted: Boolean;
      out AError: string): Boolean; static;
    class function SetMute(const AName: string; AFlow: TAudioEndpointFlow; AMuted: Boolean;
      out AError: string): Boolean; static;
    // 0..1 as the Windows volume slider (scalar).
    class function GetVolume(const AName: string; AFlow: TAudioEndpointFlow; out AVolume: Single;
      out AError: string): Boolean; static;
    class function SetVolume(const AName: string; AFlow: TAudioEndpointFlow; AVolume: Single;
      out AError: string): Boolean; static;
  end;

implementation

uses
{$IFDEF FPC}
  Windows, ActiveX,
{$ELSE}
  Winapi.Windows, Winapi.ActiveX,
{$ENDIF}
  TAudio.Windows;

const
  DEVICE_STATE_ACTIVE = 1;
  FRIENDLY_NAME_FMTID = '{A45C254E-DF1C-4EFD-8020-67D146A850E0}';
  FRIENDLY_NAME_PID = 14;

type
  TEndpointAction = (eaNone, eaGetMute, eaSetMute, eaGetVolume, eaSetVolume);

function FlowValue(AFlow: TAudioEndpointFlow): Integer;
begin
  if AFlow = aefCapture then
    Result:=eCapture
  else
    Result:=eRender;
end;

function FlowText(AFlow: TAudioEndpointFlow): string;
begin
  if AFlow = aefCapture then
    Result:='recording'
  else
    Result:='playback';
end;

function ListDevices(AFlow: TAudioEndpointFlow; out ANames: TArray<string>; out ADevices: TArray<IMMDevice>;
  out AError: string): Boolean;
var
  Enumerator: IMMDeviceEnumerator;
  Collection: IMMDeviceCollection;
  Count, I: UINT;
  Device: IMMDevice;
  N: Integer;
begin
  Result:=False;
  ANames:=nil;
  ADevices:=nil;
  AError:='';
  if Failed(CoCreateInstance(CLSID_MMDeviceEnumerator, nil, CLSCTX_ALL, IID_IMMDeviceEnumerator, Enumerator)) then
  begin
    AError:='no audio device enumerator';
    Exit;
  end;
  if Failed(Enumerator.EnumAudioEndpoints(FlowValue(AFlow), DEVICE_STATE_ACTIVE, Collection)) OR
    Failed(Collection.GetCount(Count)) then
  begin
    AError:='cannot list the audio devices';
    Exit;
  end;
  N:=0;
  SetLength(ANames, Count);
  SetLength(ADevices, Count);
  if Count > 0 then
    for I:=0 to Count - 1 do
    begin
      Device:=nil;
      if Succeeded(Collection.Item(I, Device)) then
      begin
        ANames[N]:=AudioDeviceProperty(Device, FRIENDLY_NAME_FMTID, FRIENDLY_NAME_PID);
        ADevices[N]:=Device;
        Inc(N);
      end;
    end;
  SetLength(ANames, N);
  SetLength(ADevices, N);
  Result:=True;
end;

function Quoted(const ANames: TArray<string>): string;
var
  I: Integer;
begin
  Result:='';
  for I:=0 to High(ANames) do
  begin
    if I > 0 then
      Result:=Result + ', ';
    Result:=Result + '"' + ANames[I] + '"';
  end;
  if Result = '' then
    Result:='none';
end;

function FindDevice(const AName: string; AFlow: TAudioEndpointFlow; out ADevice: IMMDevice; out AFriendly: string;
  out AError: string): Boolean;
var
  Names: TArray<string>;
  Devices: TArray<IMMDevice>;
  I, Hit, Hits: Integer;
  Wanted: string;
begin
  Result:=False;
  ADevice:=nil;
  AFriendly:='';
  Wanted:=Trim(AName);
  if Wanted = '' then
  begin
    AError:='no device name';
    Exit;
  end;
  if NOT ListDevices(AFlow, Names, Devices, AError) then
    Exit;
  Hit:=-1;
  for I:=0 to High(Names) do
    if SameText(Names[I], Wanted) then
    begin
      Hit:=I;
      Break;
    end;
  if Hit < 0 then
  begin
    Hits:=0;
    for I:=0 to High(Names) do
      if Pos(LowerCase(Wanted), LowerCase(Names[I])) > 0 then
      begin
        Hit:=I;
        Inc(Hits);
      end;
    if Hits > 1 then
    begin
      AError:=Format('"%s" names more than one %s device (there are: %s)', [Wanted, FlowText(AFlow), Quoted(Names)]);
      Exit;
    end;
  end;
  if Hit < 0 then
  begin
    AError:=Format('no %s device "%s" (there are: %s)', [FlowText(AFlow), Wanted, Quoted(Names)]);
    Exit;
  end;
  ADevice:=Devices[Hit];
  AFriendly:=Names[Hit];
  Result:=True;
end;

function WithCom: Boolean;
var
  R: HRESULT;
begin
  R:=CoInitializeEx(nil, COINIT_MULTITHREADED);
  Result:=(R = S_OK) OR (R = S_FALSE);
end;

function Run(const AName: string; AFlow: TAudioEndpointFlow; AAction: TEndpointAction; var ABool: Boolean;
  var ALevel: Single; out AFriendly: string; out AError: string): Boolean;
var
  Inited: Boolean;
  Device: IMMDevice;
  Unknown: IUnknown;
  Volume: IAudioEndpointVolume;
  B: BOOL;
  HR: HRESULT;
begin
  Result:=False;
  AError:='';
  Inited:=WithCom;
  try
    if NOT FindDevice(AName, AFlow, Device, AFriendly, AError) then
      Exit;
    if AAction = eaNone then
      Exit(True);
    if Failed(Device.Activate(IID_IAudioEndpointVolume, CLSCTX_ALL, nil, Unknown)) OR
      NOT Supports(Unknown, IAudioEndpointVolume, Volume) then
    begin
      AError:=Format('device "%s" has no volume control', [AFriendly]);
      Exit;
    end;
    case AAction of
      eaGetMute:
        begin
          HR:=Volume.GetMute(B);
          ABool:=B;
        end;
      eaSetMute:
        HR:=Volume.SetMute(ABool, nil);
      eaGetVolume:
        HR:=Volume.GetMasterVolumeLevelScalar(ALevel);
      eaSetVolume:
        begin
          if ALevel < 0 then
            ALevel:=0
          else if ALevel > 1 then
            ALevel:=1;
          HR:=Volume.SetMasterVolumeLevelScalar(ALevel, nil);
        end;
    else
      HR:=S_OK;
    end;
    if Failed(HR) then
    begin
      AError:=Format('device "%s": error %.8x', [AFriendly, Cardinal(HR)]);
      Exit;
    end;
    Result:=True;
  finally
    Volume:=nil;
    Unknown:=nil;
    Device:=nil;
    if Inited then
      CoUninitialize;
  end;
end;

{ TAudioEndpoint }

class function TAudioEndpoint.Names(AFlow: TAudioEndpointFlow; out ANames: TArray<string>; out AError: string): Boolean;
var
  Inited: Boolean;
  Devices: TArray<IMMDevice>;
begin
  Inited:=WithCom;
  try
    Result:=ListDevices(AFlow, ANames, Devices, AError);
    Devices:=nil;
  finally
    if Inited then
      CoUninitialize;
  end;
end;

class function TAudioEndpoint.Resolve(const AName: string; AFlow: TAudioEndpointFlow; out AFriendlyName: string;
  out AError: string): Boolean;
var
  B: Boolean;
  L: Single;
begin
  B:=False;
  L:=0;
  Result:=Run(AName, AFlow, eaNone, B, L, AFriendlyName, AError);
end;

class function TAudioEndpoint.GetMute(const AName: string; AFlow: TAudioEndpointFlow; out AMuted: Boolean;
  out AError: string): Boolean;
var
  F: string;
  L: Single;
begin
  AMuted:=False;
  L:=0;
  Result:=Run(AName, AFlow, eaGetMute, AMuted, L, F, AError);
end;

class function TAudioEndpoint.SetMute(const AName: string; AFlow: TAudioEndpointFlow; AMuted: Boolean;
  out AError: string): Boolean;
var
  F: string;
  L: Single;
begin
  L:=0;
  Result:=Run(AName, AFlow, eaSetMute, AMuted, L, F, AError);
end;

class function TAudioEndpoint.GetVolume(const AName: string; AFlow: TAudioEndpointFlow; out AVolume: Single;
  out AError: string): Boolean;
var
  F: string;
  B: Boolean;
begin
  AVolume:=0;
  B:=False;
  Result:=Run(AName, AFlow, eaGetVolume, B, AVolume, F, AError);
end;

class function TAudioEndpoint.SetVolume(const AName: string; AFlow: TAudioEndpointFlow; AVolume: Single;
  out AError: string): Boolean;
var
  F: string;
  B: Boolean;
begin
  B:=False;
  Result:=Run(AName, AFlow, eaSetVolume, B, AVolume, F, AError);
end;

end.
