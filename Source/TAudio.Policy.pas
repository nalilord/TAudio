unit TAudio.Policy;

// Optional, undocumented Windows policy interfaces. Calls change persistent
// Windows settings. Pass an empty route ID to clear just that process/role.
interface

uses TAudio.WinRT, TAudio.Endpoint, TAudio.DeviceInfo;

type
  TAudioPolicy = class(TAudioWinRT)
  public
    procedure SetDefault(const Id: string; Role: TAudioRole);
    procedure SetEnabled(const Id: string; Enabled: Boolean);
    procedure SetRoute(Pid: Cardinal; Flow: TAudioEndpointFlow; Role: TAudioRole; const Id: string);
    function GetRoute(Pid: Cardinal; Flow: TAudioEndpointFlow; Role: TAudioRole): string;
  end;

implementation

uses Winapi.Windows, Winapi.ActiveX, Winapi.WinRT, System.Win.ComObj, System.SysUtils;

const
  PolicyClass: TGUID = '{870AF99C-171D-4F9E-AF0D-E63DF40C2BC9}';
  RouteClass = 'Windows.Media.Internal.AudioPolicyConfig';
  Legacy: TGUID = '{2A59116D-6C4F-45E0-A74F-707E3FEF9258}';
  Prefix = '\\?\SWD#MMDEVAPI#';
  Suffix: array[TAudioEndpointFlow] of string =
    ('#{e6327cad-dcec-4949-ae8a-991e976a79d2}', '#{2eef81be-33fa-4800-9670-1cd474972c3f}');

type
  IEndpointPolicy = interface(IUnknown)
    ['{F8679F50-850A-41CF-9C72-430F290290C8}']
    // Ten unused policy slots precede the endpoint methods.
    procedure Slot0; stdcall;
    procedure Slot1; stdcall;
    procedure Slot2; stdcall;
    procedure Slot3; stdcall;
    procedure Slot4; stdcall;
    procedure Slot5; stdcall;
    procedure Slot6; stdcall;
    procedure Slot7; stdcall;
    procedure Slot8; stdcall;
    procedure Slot9; stdcall;
    function SetDefaultEndpoint(Id: PChar; Role: Integer): HRESULT; stdcall;
    function SetEndpointVisibility(Id: PChar; Visible: BOOL): HRESULT; stdcall;
  end;
  IRoutePolicy = interface(IInspectable)
    ['{AB3D4648-E242-459F-B02F-541C70306324}']
    // Both known IIDs have nineteen slots before the persisted routes.
    procedure Slot0; stdcall;
    procedure Slot1; stdcall;
    procedure Slot2; stdcall;
    procedure Slot3; stdcall;
    procedure Slot4; stdcall;
    procedure Slot5; stdcall;
    procedure Slot6; stdcall;
    procedure Slot7; stdcall;
    procedure Slot8; stdcall;
    procedure Slot9; stdcall;
    procedure Slot10; stdcall;
    procedure Slot11; stdcall;
    procedure Slot12; stdcall;
    procedure Slot13; stdcall;
    procedure Slot14; stdcall;
    procedure Slot15; stdcall;
    procedure Slot16; stdcall;
    procedure Slot17; stdcall;
    procedure Slot18; stdcall;
    function SetPersisted(Pid: Cardinal; Flow, Role: Integer; Id: HSTRING): HRESULT; stdcall;
    function GetPersisted(Pid: Cardinal; Flow, Role: Integer; out Id: HSTRING): HRESULT; stdcall;
  end;

function EndpointPolicy(const Id: string): IEndpointPolicy;
begin
  if Id = '' then raise EArgumentException.Create('Missing endpoint ID');
  OleCheck(CoCreateInstance(PolicyClass, nil, CLSCTX_ALL, IEndpointPolicy, Result));
end;

function Routes(Pid: Cardinal): IRoutePolicy;
var
  Factory: IInspectable;
begin
  if Pid = 0 then raise EArgumentException.Create('Missing process ID');
  try
    Factory:=AudioFactory(RouteClass, IRoutePolicy);
  except
    on E: EOleSysError do
    begin
      if E.ErrorCode <> E_NOINTERFACE then raise;
      Factory:=AudioFactory(RouteClass, Legacy);
    end;
  end;
  // RoGetActivationFactory already queried the requested interface.
  Result:=IRoutePolicy(Factory);
end;

procedure TAudioPolicy.SetDefault(const Id: string; Role: TAudioRole);
begin
  OleCheck(EndpointPolicy(Id).SetDefaultEndpoint(PChar(Id), Ord(Role)));
end;

procedure TAudioPolicy.SetEnabled(const Id: string; Enabled: Boolean);
begin
  OleCheck(EndpointPolicy(Id).SetEndpointVisibility(PChar(Id), Enabled));
end;

procedure TAudioPolicy.SetRoute(Pid: Cardinal; Flow: TAudioEndpointFlow; Role: TAudioRole; const Id: string);
var
  H: HSTRING;
begin
  H:=0;
  if Id <> '' then H:=NewHString(Prefix + Id + Suffix[Flow]);
  try
    OleCheck(Routes(Pid).SetPersisted(Pid, Ord(Flow), Ord(Role), H));
  finally
    WindowsDeleteString(H);
  end;
end;

function TAudioPolicy.GetRoute(Pid: Cardinal; Flow: TAudioEndpointFlow; Role: TAudioRole): string;
var
  H: HSTRING;
  HR: HRESULT;
begin
  H:=0;
  HR:=Routes(Pid).GetPersisted(Pid, Ord(Flow), Ord(Role), H);
  if HR = HRESULT($80070490) then Exit('');
  OleCheck(HR);
  Result:=TakeHString(H);
  if SameText(Copy(Result, 1, Length(Prefix)), Prefix) and
    SameText(Copy(Result, Length(Result)-Length(Suffix[Flow])+1, MaxInt), Suffix[Flow]) then
    Result:=Copy(Result, Length(Prefix)+1, Length(Result)-Length(Prefix)-Length(Suffix[Flow]));
end;

end.
