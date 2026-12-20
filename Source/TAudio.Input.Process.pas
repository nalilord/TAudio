unit TAudio.Input.Process;

interface

uses
  Winapi.Windows, System.Classes, TAudio.Windows, TAudio.Input.WASAPI;

type
  TAudioProcessMode = (apmIncludeProcessTree, apmExcludeProcessTree);

  // The target PID includes descendants. Name resolution is repeated on Open.
  TAudioInputProcess = class(TAudioInputWASAPI)
  private
    FProcessId, FTargetId: Cardinal;
    FExecutable: string;
    FProcess: THandle;
    FMode: TAudioProcessMode;
    FOnProcessExit: TNotifyEvent;
  protected
    function ActivateCapture(out Format: PWaveFormatEx): IAudioClient; override;
    procedure CheckSource; override;
  public
    class function Supported: Boolean; static;
    class function FindProcess(const Executable: string): Cardinal; static;
    class function WindowProcess(Window: HWND): Cardinal; static;
    procedure Close; override;
    property ProcessId: Cardinal read FProcessId write FProcessId;
    property Executable: string read FExecutable write FExecutable;
    property TargetId: Cardinal read FTargetId;
    property Mode: TAudioProcessMode read FMode write FMode;
    property OnProcessExit: TNotifyEvent read FOnProcessExit write FOnProcessExit;
  end;

implementation

uses
  Winapi.ActiveX, Winapi.TlHelp32, System.SysUtils, System.SyncObjs, TAudio.Input;

type
  IActivation = interface(IUnknown)
    ['{72A22D78-CDE4-431D-B8CC-843A71199B6D}']
    function GetActivateResult(out Status: HRESULT; out Client: IUnknown): HRESULT; stdcall;
  end;

  ICompletion = interface(IUnknown)
    ['{41D949AB-9862-444A-80F6-C261334DA5EB}']
    function ActivateCompleted(const Operation: IActivation): HRESULT; stdcall;
  end;

  IAgileMarker = interface(IUnknown)
    ['{94EA2B94-E9CC-49E0-C0FF-EE64CA8F5B90}']
  end;

  TCompletion = class(TInterfacedObject, ICompletion, IAgileMarker)
    Done: TEvent;
    Params: record
      Kind, Pid, Mode: Cardinal;
    end;
    Blob: TAudioPropVariant;
    destructor Destroy; override;
    function ActivateCompleted(const Operation: IActivation): HRESULT; stdcall;
  end;

function ActivateAudioInterfaceAsync(Path: PWideChar; const IID: TGUID; Params: Pointer;
  const Handler: ICompletion; out Operation: IActivation): HRESULT; stdcall;
  external 'Mmdevapi.dll' delayed;

destructor TCompletion.Destroy;
begin
  Done.Free;
  inherited;
end;

function TCompletion.ActivateCompleted(const Operation: IActivation): HRESULT;
begin
  Done.SetEvent;
  Result:=S_OK;
end;

class function TAudioInputProcess.Supported: Boolean;
begin
  Result:=TOSVersion.Check(10) and (TOSVersion.Build >= 20348);
end;

class function TAudioInputProcess.WindowProcess(Window: HWND): Cardinal;
begin
  Result:=0;
  if GetWindowThreadProcessId(Window, @Result) = 0 then RaiseLastOSError;
end;

class function TAudioInputProcess.FindProcess(const Executable: string): Cardinal;
var
  Snapshot: THandle;
  Entry: TProcessEntry32;
  Candidates: TArray<TProcessEntry32>;
  Item, Parent: TProcessEntry32;
  Child: Boolean;
begin
  Result:=0;
  Snapshot:=CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if Snapshot = INVALID_HANDLE_VALUE then RaiseLastOSError;
  try
    Entry.dwSize:=SizeOf(Entry);
    if Process32First(Snapshot, Entry) then
      repeat
        if SameText(Entry.szExeFile, Executable) then
          Candidates:=Candidates + [Entry];
      until not Process32Next(Snapshot, Entry);
  finally
    CloseHandle(Snapshot);
  end;
  // Collapse a browser's same-name helper processes into one root.
  for Item in Candidates do
  begin
    Child:=False;
    for Parent in Candidates do
      if Item.th32ParentProcessID = Parent.th32ProcessID then Child:=True;
    if Child then Continue;
    if Result <> 0 then
      raise EAudioInputError.Create('Multiple application roots match. Select a PID.');
    Result:=Item.th32ProcessID;
  end;
end;

function TAudioInputProcess.ActivateCapture(out Format: PWaveFormatEx): IAudioClient;
var
  Handler: TCompletion;
  Keep: ICompletion;
  Operation: IActivation;
  Client: IUnknown;
  Status: HRESULT;
begin
  if not Supported then
    raise EAudioInputError.Create('Process capture requires Windows build 20348 or later');
  if (DeviceId <> '') or ((FProcessId <> 0) and (FExecutable <> '')) then
    raise EAudioInputError.Create('Specify one process target and no endpoint');
  FTargetId:=FProcessId;
  if FExecutable <> '' then FTargetId:=FindProcess(FExecutable);
  if FTargetId = 0 then raise EAudioInputError.Create('No running target process');
  FProcess:=OpenProcess(SYNCHRONIZE, False, FTargetId);
  if FProcess = 0 then RaiseLastOSError;
  Loopback:=True;
  KeepLoopbackAlive:=False;
  Handler:=TCompletion.Create;
  Keep:=Handler;
  Handler.Done:=TEvent.Create(nil, True, False, '');
  Handler.Params.Kind:=1;
  Handler.Params.Pid:=FTargetId;
  Handler.Params.Mode:=Ord(FMode);
  Handler.Blob.Vt:=65; // VT_BLOB, borrowed for the activation
  Handler.Blob.Count:=SizeOf(Handler.Params);
  Handler.Blob.Data:=@Handler.Params;
  CheckHR(ActivateAudioInterfaceAsync('VAD\Process_Loopback', IID_IAudioClient, @Handler.Blob,
    Keep, Operation), 'ActivateAudioInterfaceAsync');
  if Handler.Done.WaitFor(5000) <> wrSignaled then
    raise EAudioInputError.Create('Process capture activation timed out');
  CheckHR(Operation.GetActivateResult(Status, Client), 'GetActivateResult');
  CheckHR(Status, 'Process loopback');
  Result:=Client as IAudioClient;
  // The virtual device does not implement GetMixFormat.
  Format:=CoTaskMemAlloc(SizeOf(TWaveFormatEx));
  if Format = nil then raise EOutOfMemory.Create('Capture format');
  Format^.wFormatTag:=WAVE_FORMAT_IEEE_FLOAT;
  Format^.nChannels:=2;
  Format^.nSamplesPerSec:=48000;
  Format^.nAvgBytesPerSec:=384000;
  Format^.nBlockAlign:=8;
  Format^.wBitsPerSample:=32;
  Format^.cbSize:=0;
end;

procedure TAudioInputProcess.CheckSource;
begin
  if WaitForSingleObject(FProcess, 0) = WAIT_OBJECT_0 then
  begin
    if Assigned(FOnProcessExit) then FOnProcessExit(Self);
    raise EAudioInputError.Create('Target process exited');
  end;
end;

procedure TAudioInputProcess.Close;
begin
  inherited;
  if FProcess <> 0 then CloseHandle(FProcess);
  FProcess:=0;
  FTargetId:=0;
end;

end.
