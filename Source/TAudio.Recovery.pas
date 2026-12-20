unit TAudio.Recovery;

interface

uses System.Classes, TAudio.Input.WASAPI, TAudio.Monitor;

type
  // The caller owns Source and Monitor. This controller owns their lifecycle
  // while connected. Call Poll on the opening thread, never from OnData.
  TAudioRecovery = class
  private
    FSource: TAudioInputWASAPI;
    FMonitor: TAudioMonitor;
    FConnected, FStarted: Boolean;
    FFailed: Integer;
    FNext: UInt64;
    FId, FError: string;
    procedure Failure(Sender: TObject; const Message: string);
    function SelectedId: string;
    function CanRetry: Boolean;
  public
    FollowDefaultDevice, AutoReconnect: Boolean;
    ReconnectIntervalMs: Cardinal;
    OnDeviceLost, OnDeviceRestored: TNotifyEvent;
    constructor Create(Source: TAudioInputWASAPI; Monitor: TAudioMonitor = nil);
    destructor Destroy; override;
    procedure Start;
    procedure Poll;
    procedure Stop;
    property Connected: Boolean read FConnected;
    property LastError: string read FError;
  end;

implementation

uses Winapi.Windows, System.SysUtils, System.SyncObjs, TAudio.Input.Process,
  TAudio.DeviceInfo, TAudio.Endpoint;

constructor TAudioRecovery.Create(Source: TAudioInputWASAPI; Monitor: TAudioMonitor);
begin
  inherited Create;
  if (Source = nil) or Assigned(Source.OnError) or ((Monitor <> nil) and Assigned(Source.OnData)) then
    raise EArgumentException.Create('Recovery requires available input callbacks');
  FSource:=Source;
  FMonitor:=Monitor;
  ReconnectIntervalMs:=1000;
  AutoReconnect:=True;
  FollowDefaultDevice:=(Source.DeviceId = '') and not (Source is TAudioInputProcess);
end;

destructor TAudioRecovery.Destroy;
begin
  Stop;
  inherited;
end;

procedure TAudioRecovery.Failure(Sender: TObject; const Message: string);
begin
  TInterlocked.Exchange(FFailed, 1);
end;

function TAudioRecovery.SelectedId: string;
begin
  if not FollowDefaultDevice then Exit(FSource.DeviceId);
  if FSource.Loopback then Result:=TAudioDevice.DefaultId(aefRender)
  else Result:=TAudioDevice.DefaultId(aefCapture);
end;

function TAudioRecovery.CanRetry: Boolean;
begin
  // After exit a numeric PID can be reused by an unrelated process.
  Result:=AutoReconnect and (not (FSource is TAudioInputProcess) or
    (TAudioInputProcess(FSource).Executable <> ''));
end;

procedure TAudioRecovery.Start;
begin
  if FStarted then Exit;
  if FollowDefaultDevice and ((FSource.DeviceId <> '') or (FSource is TAudioInputProcess)) then
    raise EArgumentException.Create('Following the default requires an unnamed endpoint');
  FStarted:=True;
  FSource.OnError:=Failure;
  if FMonitor <> nil then FSource.OnData:=FMonitor.Receive;
  FNext:=0;
  Poll;
end;

procedure TAudioRecovery.Poll;
var
  Lost: Boolean;
begin
  if not FStarted then Exit;
  Lost:=TInterlocked.CompareExchange(FFailed, 0, 0) <> 0;
  if not Lost and (GetTickCount64 < FNext) then Exit;
  FNext:=GetTickCount64 + ReconnectIntervalMs;
  if FConnected then
  begin
    if not Lost and (not FollowDefaultDevice or SameText(FId, SelectedId)) then Exit;
    FSource.Close;
    if Lost then FError:=FSource.LastError;
    FConnected:=False;
    if Assigned(OnDeviceLost) then OnDeviceLost(Self);
    if not FStarted then Exit;
    if not CanRetry then
    begin
      Stop;
      Exit;
    end;
  end;
  TInterlocked.Exchange(FFailed, 0);
  try
    FId:=SelectedId;
    FSource.Open;
    if FMonitor <> nil then FMonitor.Prepare(FSource);
    FError:='';
    FSource.Start;
    FConnected:=True;
  except
    on E: Exception do
    begin
      FSource.Close;
      FError:=E.Message;
      if not CanRetry then
      begin
        Stop;
        raise;
      end;
      Exit;
    end;
  end;
  if Assigned(OnDeviceRestored) then OnDeviceRestored(Self);
end;

procedure TAudioRecovery.Stop;
begin
  if not FStarted then Exit;
  FSource.Close;
  FSource.OnError:=nil;
  if FMonitor <> nil then FSource.OnData:=nil;
  FConnected:=False;
  FStarted:=False;
end;

end.
