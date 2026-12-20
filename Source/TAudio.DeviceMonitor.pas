unit TAudio.DeviceMonitor;

interface

uses TAudio.Windows, TAudio.Types, TAudio.Endpoint, TAudio.DeviceInfo;

type
  TAudioDeviceSnapshot = record
    Device: TAudioDeviceInfo;
    Flow: TAudioEndpointFlow;
    Levels: TAudioEndpointLevels;
  end;
  TAudioDevices = TArray<TAudioDeviceSnapshot>;
  TAudioDeviceEvent = procedure(Sender: TObject; const Item: TAudioDeviceSnapshot) of object;
  TAudioDefaultEvent = procedure(Sender: TObject; Flow: TAudioEndpointFlow; Role: TAudioRole;
    const Id: string) of object;

  // Poll from a timer or control loop. Callbacks run synchronously on that thread.
  TAudioDeviceMonitor = class
  private
    FItems: TAudioDevices;
    FEnumerator: IMMDeviceEnumerator;
    FNotification, FVolumeEvent: IUnknown;
    FVolumes: TArray<IAudioEndpointVolume>;
    FInitialized, FRegistered, FBound: Boolean;
    FDefaults: array[TAudioEndpointFlow, TAudioRole] of string;
    procedure BindVolumes(const Items: TAudioDevices);
  public
    OnDeviceAdded, OnDeviceRemoved, OnDeviceStateChanged, OnVolumeChanged, OnMuteChanged: TAudioDeviceEvent;
    OnDefaultDeviceChanged: TAudioDefaultEvent;
    destructor Destroy; override;
    procedure Start;
    procedure Stop;
    function WaitForChange(TimeoutMs: Cardinal): Boolean;
    procedure Poll;
    property Items: TAudioDevices read FItems;
  end;

implementation

uses Winapi.Windows, Winapi.ActiveX, System.SysUtils, System.Win.ComObj,
  System.SyncObjs, TAudio.Input.WASAPI;

type
  IDeviceEvents = interface(IUnknown)
    ['{7991EEC9-7E89-4D85-8390-6C703CEC60C0}']
    function StateChanged(Id: PChar; State: DWORD): HRESULT; stdcall;
    function Added(Id: PChar): HRESULT; stdcall;
    function Removed(Id: PChar): HRESULT; stdcall;
    function DefaultChanged(Flow, Role: Integer; Id: PChar): HRESULT; stdcall;
    function PropertyChanged(Id: PChar; Key: TAudioPropertyKey): HRESULT; stdcall;
  end;
  ILevelEvents = interface(IUnknown)
    ['{657804FA-D6AD-4496-8A60-352752AF4F89}']
    function Notify(Data: Pointer): HRESULT; stdcall;
  end;
  IChangeSignal = interface(IUnknown)
    ['{93EB67F5-62DC-4532-A165-25EE79A0CD4A}']
    function Wait(TimeoutMs: Cardinal): Boolean;
  end;

  // COM callbacks can arrive concurrently. Only wake the owner's control loop.
  TChangeSignal = class(TInterfacedObject, IDeviceEvents, ILevelEvents, IChangeSignal)
  private
    FEvent: TEvent;
  public
    constructor Create;
    destructor Destroy; override;
    function StateChanged(Id: PChar; State: DWORD): HRESULT; stdcall;
    function Added(Id: PChar): HRESULT; stdcall;
    function Removed(Id: PChar): HRESULT; stdcall;
    function DefaultChanged(Flow, Role: Integer; Id: PChar): HRESULT; stdcall;
    function PropertyChanged(Id: PChar; Key: TAudioPropertyKey): HRESULT; stdcall;
    function Notify(Data: Pointer): HRESULT; stdcall;
    function Wait(TimeoutMs: Cardinal): Boolean;
  end;

constructor TChangeSignal.Create;
begin
  inherited;
  FEvent:=TEvent.Create(nil, False, False, '');
end;

destructor TChangeSignal.Destroy;
begin
  FEvent.Free;
  inherited;
end;

function TChangeSignal.Wait(TimeoutMs: Cardinal): Boolean;
begin
  Result:=FEvent.WaitFor(TimeoutMs) = wrSignaled;
end;

function TChangeSignal.Notify(Data: Pointer): HRESULT;
begin
  FEvent.SetEvent;
  Result:=S_OK;
end;

function TChangeSignal.StateChanged(Id: PChar; State: DWORD): HRESULT;
begin
  Result:=Notify(nil);
end;

function TChangeSignal.Added(Id: PChar): HRESULT;
begin
  Result:=Notify(nil);
end;

function TChangeSignal.Removed(Id: PChar): HRESULT;
begin
  Result:=Notify(nil);
end;

function TChangeSignal.DefaultChanged(Flow, Role: Integer; Id: PChar): HRESULT;
begin
  Result:=Notify(nil);
end;

function TChangeSignal.PropertyChanged(Id: PChar; Key: TAudioPropertyKey): HRESULT;
begin
  Result:=Notify(nil);
end;

destructor TAudioDeviceMonitor.Destroy;
begin
  Stop;
  inherited;
end;

procedure TAudioDeviceMonitor.Start;
var
  HR: HRESULT;
  Listener: IDeviceEvents;
begin
  if FRegistered then Exit;
  HR:=CoInitializeEx(nil, COINIT_MULTITHREADED);
  if HR <> RPC_E_CHANGED_MODE then OleCheck(HR);
  FInitialized:=Succeeded(HR);
  try
    OleCheck(CoCreateInstance(CLSID_MMDeviceEnumerator, nil, CLSCTX_ALL, IID_IMMDeviceEnumerator, FEnumerator));
    Listener:=TChangeSignal.Create;
    FNotification:=Listener;
    FVolumeEvent:=Listener as ILevelEvents;
    OleCheck(FEnumerator.RegisterEndpointNotificationCallback(FNotification));
    FRegistered:=True;
    Poll;
  except
    Stop;
    raise;
  end;
end;

procedure TAudioDeviceMonitor.BindVolumes(const Items: TAudioDevices);
var
  V: IAudioEndpointVolume;
  Device: IMMDevice;
  U: IUnknown;
  S: TAudioDeviceSnapshot;
begin
  for V in FVolumes do V.UnregisterControlChangeNotify(FVolumeEvent);
  FVolumes:=nil;
  for S in Items do
    if (S.Device.State = 1) and Succeeded(FEnumerator.GetDevice(PChar(S.Device.Id), Device)) and
      Succeeded(Device.Activate(IID_IAudioEndpointVolume, CLSCTX_ALL, nil, U)) then
    begin
      V:=U as IAudioEndpointVolume;
      if Succeeded(V.RegisterControlChangeNotify(FVolumeEvent)) then FVolumes:=FVolumes + [V];
    end;
end;

procedure TAudioDeviceMonitor.Stop;
begin
  if FRegistered then
  begin
    FEnumerator.UnregisterEndpointNotificationCallback(FNotification);
    FRegistered:=False;
  end;
  BindVolumes(nil);
  FBound:=False;
  FEnumerator:=nil;
  FVolumeEvent:=nil;
  FNotification:=nil;
  if FInitialized then CoUninitialize;
  FInitialized:=False;
end;

function TAudioDeviceMonitor.WaitForChange(TimeoutMs: Cardinal): Boolean;
begin
  if not FRegistered then raise EInvalidOpException.Create('Call Start before WaitForChange');
  Result:=(FNotification as IChangeSignal).Wait(TimeoutMs);
  if Result then Poll;
end;

function Find(const Items: TAudioDevices; const Id: string): Integer;
var
  I: Integer;
begin
  for I:=0 to High(Items) do
    if SameText(Items[I].Device.Id, Id) then Exit(I);
  Result:=-1;
end;

function SameEndpoints(const A, B: TAudioDevices): Boolean;
var
  I: Integer;
begin
  if Length(A) <> Length(B) then Exit(False);
  for I:=0 to High(A) do
    if (A[I].Device.Id <> B[I].Device.Id) or (A[I].Device.State <> B[I].Device.State) then
      Exit(False);
  Result:=True;
end;

function VolumeChanged(const A, B: TAudioEndpointLevels): Boolean;
var
  I: Integer;
begin
  if (A.Volume <> B.Volume) or (Length(A.Channels) <> Length(B.Channels)) then Exit(True);
  for I:=0 to High(A.Channels) do
    if A.Channels[I] <> B.Channels[I] then Exit(True);
  Result:=False;
end;

procedure TAudioDeviceMonitor.Poll;
var
  Old, Current: TAudioDevices;
  Flow: TAudioEndpointFlow;
  Role: TAudioRole;
  D: TAudioDeviceInfo;
  S: TAudioDeviceSnapshot;
  Handle: TAudioDevice;
  Id: string;
  I: Integer;
begin
  Old:=FItems;
  for Flow:=Low(Flow) to High(Flow) do
    for D in TAudioInputWASAPI.EnumerateDevices(Flow = aefRender) do
    begin
      if D.Id = '' then Continue;
      S:=Default(TAudioDeviceSnapshot);
      S.Flow:=Flow;
      S.Device:=D;
      if D.State = 1 then
        try
          Handle:=TAudioDevice.Create(D.Id);
          try
            S.Levels:=Handle.Levels;
          finally
            Handle.Free;
          end;
        except
          on E: EOleSysError do S.Levels.Available:=False;
        end;
      Current:=Current + [S];
    end;
  if FRegistered and (not FBound or not SameEndpoints(Old, Current)) then
  begin
    BindVolumes(Current);
    FBound:=True;
  end;
  FItems:=Current;
  for S in Current do
  begin
    I:=Find(Old, S.Device.Id);
    if I < 0 then
    begin
      if Assigned(OnDeviceAdded) then OnDeviceAdded(Self, S);
      Continue;
    end;
    if (Old[I].Device.State <> S.Device.State) and Assigned(OnDeviceStateChanged) then OnDeviceStateChanged(Self, S);
    if not (S.Levels.Available and Old[I].Levels.Available) then Continue;
    if VolumeChanged(Old[I].Levels, S.Levels) and Assigned(OnVolumeChanged) then OnVolumeChanged(Self, S);
    if (Old[I].Levels.Muted <> S.Levels.Muted) and Assigned(OnMuteChanged) then OnMuteChanged(Self, S);
  end;
  if Assigned(OnDeviceRemoved) then
    for S in Old do
      if Find(Current, S.Device.Id) < 0 then OnDeviceRemoved(Self, S);
  for Flow:=Low(Flow) to High(Flow) do
    for Role:=Low(Role) to High(Role) do
    begin
      Id:=TAudioDevice.DefaultId(Flow, Role);
      if Id = FDefaults[Flow, Role] then Continue;
      FDefaults[Flow, Role]:=Id;
      if Assigned(OnDefaultDeviceChanged) then OnDefaultDeviceChanged(Self, Flow, Role, Id);
    end;
end;

end.
