unit TAudio.WinRT;

interface

uses Winapi.WinRT;

type
  TAudioWinRT = class
  private
    FInitialized: Boolean;
  public
    constructor Create;
    destructor Destroy; override;
  end;

function NewHString(const S: string): HSTRING;
function TakeHString(H: HSTRING): string;
function AudioFactory(const Name: string; const Id: TGUID): IInspectable;

implementation

uses Winapi.Windows, System.Win.ComObj;

// Explicit 32-bit RO_INIT_TYPE even with the Delphi small-enum projection.
function InitializeRuntime(Mode: Cardinal): HRESULT; stdcall; external 'combase.dll' name 'RoInitialize' delayed;

constructor TAudioWinRT.Create;
var
  HR: HRESULT;
begin
  inherited;
  HR:=InitializeRuntime(1);
  if HR <> HRESULT($80010106) then OleCheck(HR);
  FInitialized:=Succeeded(HR);
end;

destructor TAudioWinRT.Destroy;
begin
  if FInitialized then RoUninitialize;
  inherited;
end;

function NewHString(const S: string): HSTRING;
begin
  OleCheck(WindowsCreateString(PChar(S), Length(S), Result));
end;

function TakeHString(H: HSTRING): string;
var
  N: Cardinal;
  P: PWideChar;
begin
  try
    P:=WindowsGetStringRawBuffer(H, @N);
    SetString(Result, P, N);
  finally
    WindowsDeleteString(H);
  end;
end;

function AudioFactory(const Name: string; const Id: TGUID): IInspectable;
var
  H: HSTRING;
begin
  H:=NewHString(Name);
  try
    OleCheck(RoGetActivationFactory(H, Id, Result));
  finally
    WindowsDeleteString(H);
  end;
end;

end.
