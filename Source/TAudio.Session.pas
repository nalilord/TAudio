unit TAudio.Session;

interface

type
  TAudioSessionState = (assInactive, assActive, assExpired);
  TAudioSessionInfo = record
    EndpointId, InstanceId, DisplayName, IconPath, ProcessName: string;
    ProcessId: Cardinal;
    State: TAudioSessionState;
    SystemSounds, MultiProcess, Muted, CanControl: Boolean;
    Volume, Peak: Single; // Peak = -1 if unavailable
  end;
  TAudioSessions = TArray<TAudioSessionInfo>;

  TAudioSession = record
    class function Enumerate(const EndpointId: string = ''): TAudioSessions; static;
    // Returns the number changed. Names target every matching render session.
    class function SetVolume(const Executable: string; Level: Single): Integer; overload; static;
    class function SetMute(const Executable: string; Muted: Boolean): Integer; overload; static;
    class function SetVolume(const Session: TAudioSessionInfo; Level: Single): Integer; overload; static;
    class function SetMute(const Session: TAudioSessionInfo; Muted: Boolean): Integer; overload; static;
  end;

  TAudioSessionEvent = procedure(Sender: TObject; const Session: TAudioSessionInfo) of object;
  TAudioSessionMonitor = class
  private
    FItems: TAudioSessions;
  public
    OnCreated, OnRemoved, OnStateChanged, OnVolumeChanged: TAudioSessionEvent;
    procedure Poll;
    property Items: TAudioSessions read FItems;
  end;

implementation

uses Winapi.Windows, Winapi.ActiveX, System.SysUtils, System.Win.ComObj, TAudio.Windows;

type
  ISessionControl = interface(IUnknown)
    ['{F4B1A599-7266-4319-A8CA-E70ACB11E8CD}']
    function GetState(out State: Integer): HRESULT; stdcall;
    function GetDisplayName(out Name: PWideChar): HRESULT; stdcall;
    function SetDisplayName(Name: PWideChar; Context: PGUID): HRESULT; stdcall;
    function GetIconPath(out Path: PWideChar): HRESULT; stdcall;
    function SetIconPath(Path: PWideChar; Context: PGUID): HRESULT; stdcall;
    function GetGroupingParam(out Value: TGUID): HRESULT; stdcall;
    function SetGroupingParam(const Value: TGUID; Context: PGUID): HRESULT; stdcall;
    function RegisterAudioSessionNotification(const Events: IUnknown): HRESULT; stdcall;
    function UnregisterAudioSessionNotification(const Events: IUnknown): HRESULT; stdcall;
  end;
  ISessionControl2 = interface(ISessionControl)
    ['{BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D}']
    function GetSessionIdentifier(out Id: PWideChar): HRESULT; stdcall;
    function GetSessionInstanceIdentifier(out Id: PWideChar): HRESULT; stdcall;
    function GetProcessId(out Pid: Cardinal): HRESULT; stdcall;
    function IsSystemSoundsSession: HRESULT; stdcall;
  end;
  ISessionList = interface(IUnknown)
    ['{E2F5BB11-0570-40CA-ACDD-3AA01277DEE8}']
    function GetCount(out Count: Integer): HRESULT; stdcall;
    function GetSession(Index: Integer; out Session: ISessionControl): HRESULT; stdcall;
  end;
  ISessionManager = interface(IUnknown)
    ['{77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F}']
    function GetAudioSessionControl(Id: PGUID; Flags: DWORD; out Control: ISessionControl): HRESULT; stdcall;
    function GetSimpleAudioVolume(Id: PGUID; Flags: DWORD; out Volume: ISimpleAudioVolume): HRESULT; stdcall;
    function GetSessionEnumerator(out List: ISessionList): HRESULT; stdcall;
  end;
  TAction = (saRead, saVolume, saMute);

const PROCESS_QUERY_LIMITED_INFORMATION = $1000;
function QueryFullProcessImageName(Process: THandle; Flags: DWORD; Name: PWideChar;
  var Size: DWORD): BOOL; stdcall; external 'kernel32.dll' name 'QueryFullProcessImageNameW';

function ExecutableName(Id: Cardinal): string;
var
  Handle: THandle;
  Size: DWORD;
begin
  Result:='';
  Handle:=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, Id);
  if Handle = 0 then Exit;
  try
    Size:=32768;
    SetLength(Result, Size);
    if not QueryFullProcessImageName(Handle, 0, PChar(Result), Size) then Size:=0;
    SetLength(Result, Size);
    Result:=ExtractFileName(Result);
  finally
    CloseHandle(Handle);
  end;
end;

function TakeString(P: PWideChar): string;
begin
  try
    Result:=P;
  finally
    CoTaskMemFree(P);
  end;
end;

function ReadInfo(const Control: ISessionControl; const Endpoint: string;
  out Item: TAudioSessionInfo; out Volume: ISimpleAudioVolume): Boolean;
var
  C: ISessionControl2;
  Meter: IAudioMeterInformation;
  P: PWideChar;
  State: Integer;
  Mute: BOOL;
  Status: HRESULT;
begin
  Result:=False;
  Item:=Default(TAudioSessionInfo);
  if not Supports(Control, ISessionControl2, C) then Exit;
  if Failed(C.GetSessionInstanceIdentifier(P)) then Exit;
  Item.InstanceId:=TakeString(P);
  Item.EndpointId:=Endpoint;
  if Failed(C.GetState(State)) then Exit;
  Item.State:=TAudioSessionState(State);
  if Succeeded(C.GetDisplayName(P)) then Item.DisplayName:=TakeString(P);
  if Succeeded(C.GetIconPath(P)) then Item.IconPath:=TakeString(P);
  Item.SystemSounds:=C.IsSystemSoundsSession = S_OK;
  Status:=C.GetProcessId(Item.ProcessId);
  Item.MultiProcess:=Status = $0889000D;
  if Succeeded(Status) and (Item.ProcessId <> 0) then
    Item.ProcessName:=ExecutableName(Item.ProcessId);
  Item.Peak:=-1;
  if Supports(Control, IAudioMeterInformation, Meter) then Meter.GetPeakValue(Item.Peak);
  Item.CanControl:=Supports(Control, ISimpleAudioVolume, Volume) and
    Succeeded(Volume.GetMasterVolume(Item.Volume)) and Succeeded(Volume.GetMute(Mute));
  if Item.CanControl then Item.Muted:=Mute;
  Result:=True;
end;

function Walk(const Endpoint, Instance, Name: string; Action: TAction; Level: Single): TAudioSessions;
var
  Enum: IMMDeviceEnumerator;
  Devices: IMMDeviceCollection;
  Device: IMMDevice;
  Unknown: IUnknown;
  Manager: ISessionManager;
  List: ISessionList;
  Control: ISessionControl;
  Volume: ISimpleAudioVolume;
  Count, I: UINT;
  N, J, Used: Integer;
  P: PWideChar;
  Id: string;
  Item: TAudioSessionInfo;
begin
  Result:=nil;
  Used:=0;
  OleCheck(CoCreateInstance(CLSID_MMDeviceEnumerator, nil, CLSCTX_ALL, IID_IMMDeviceEnumerator, Enum));
  OleCheck(Enum.EnumAudioEndpoints(eRender, 1, Devices));
  OleCheck(Devices.GetCount(Count));
  for I:=1 to Count do
  begin
    if Failed(Devices.Item(I-1, Device)) or Failed(Device.GetId(P)) then Continue;
    Id:=TakeString(P);
    if (Endpoint <> '') and not SameText(Id, Endpoint) then Continue;
    if Failed(Device.Activate(ISessionManager, CLSCTX_ALL, nil, Unknown)) then Continue;
    Manager:=Unknown as ISessionManager;
    if Failed(Manager.GetSessionEnumerator(List)) or Failed(List.GetCount(N)) then Continue;
    SetLength(Result, Used+N);
    for J:=0 to N-1 do
    begin
      if Failed(List.GetSession(J, Control)) or not ReadInfo(Control, Id, Item, Volume) then Continue;
      if Action <> saRead then
      begin
        if not Item.CanControl or (Item.State = assExpired) then Continue;
        if Instance <> '' then
        begin
          if Item.InstanceId <> Instance then Continue;
        end
        else if (Name = '') or Item.MultiProcess or Item.SystemSounds or
          not SameText(Item.ProcessName, Name) then Continue;
        if Action = saVolume then OleCheck(Volume.SetMasterVolume(Level, nil))
        else OleCheck(Volume.SetMute(Level <> 0, nil));
      end;
      Result[Used]:=Item;
      Inc(Used);
    end;
  end;
  SetLength(Result, Used);
end;

function Visit(const Endpoint, Instance, Name: string; Action: TAction; Level: Single): TAudioSessions;
var
  Status: HRESULT;
begin
  if not ((Level >= 0) and (Level <= 1)) then raise EArgumentOutOfRangeException.Create('Volume must be 0..1');
  Status:=CoInitializeEx(nil, COINIT_MULTITHREADED);
  if Status <> RPC_E_CHANGED_MODE then OleCheck(Status);
  try
    Result:=Walk(Endpoint, Instance, Name, Action, Level);
  finally
    if Succeeded(Status) then CoUninitialize;
  end;
end;

class function TAudioSession.Enumerate(const EndpointId: string): TAudioSessions;
begin
  Result:=Visit(EndpointId, '', '', saRead, 0);
end;

class function TAudioSession.SetVolume(const Executable: string; Level: Single): Integer;
begin
  Result:=Length(Visit('', '', Executable, saVolume, Level));
end;

class function TAudioSession.SetMute(const Executable: string; Muted: Boolean): Integer;
begin
  Result:=Length(Visit('', '', Executable, saMute, Ord(Muted)));
end;

class function TAudioSession.SetVolume(const Session: TAudioSessionInfo; Level: Single): Integer;
begin
  Result:=Length(Visit(Session.EndpointId, Session.InstanceId, '', saVolume, Level));
end;

class function TAudioSession.SetMute(const Session: TAudioSessionInfo; Muted: Boolean): Integer;
begin
  Result:=Length(Visit(Session.EndpointId, Session.InstanceId, '', saMute, Ord(Muted)));
end;

function Find(const Items: TAudioSessions; const S: TAudioSessionInfo): Integer;
var
  I: Integer;
begin
  for I:=0 to High(Items) do
    if (Items[I].EndpointId = S.EndpointId) and (Items[I].InstanceId = S.InstanceId) then Exit(I);
  Result:=-1;
end;

procedure TAudioSessionMonitor.Poll;
var
  Old: TAudioSessions;
  S: TAudioSessionInfo;
  I: Integer;
begin
  Old:=FItems;
  FItems:=TAudioSession.Enumerate;
  for S in FItems do
  begin
    I:=Find(Old, S);
    if I < 0 then
    begin
      if Assigned(OnCreated) then OnCreated(Self, S);
      Continue;
    end;
    if (S.State <> Old[I].State) and Assigned(OnStateChanged) then OnStateChanged(Self, S);
    if ((S.Volume <> Old[I].Volume) or (S.Muted <> Old[I].Muted)) and Assigned(OnVolumeChanged) then
      OnVolumeChanged(Self, S);
  end;
  if Assigned(OnRemoved) then
    for S in Old do
      if Find(FItems, S) < 0 then OnRemoved(Self, S);
end;

end.
