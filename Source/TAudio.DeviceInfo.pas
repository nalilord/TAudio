unit TAudio.DeviceInfo;

interface

uses Winapi.Windows, TAudio.Windows, TAudio.Endpoint;

type
  TAudioRole = (arConsole, arMultimedia, arCommunications);
  TAudioEndpointLevels = record
    Available, Muted: Boolean;
    Volume, Peak, MinDb, MaxDb, StepDb: Single;
    Step, StepCount, HardwareMask: Cardinal;
    Channels: TArray<Single>;
  end;

  // Keep on the creating thread. IDs come from EnumerateDevices.
  TAudioDevice = class
  private
    FCom: Boolean;
    FDevice: IMMDevice;
    FVolume: IAudioEndpointVolume;
    FMeter: IAudioMeterInformation;
    FClient: IAudioClient;
    FRate, FChannels, FBits: Integer;
    FMask: Cardinal;
    FDefaultUs, FMinimumUs: Int64;
    function Client: IAudioClient;
  public
    constructor Create(const Id: string);
    destructor Destroy; override;
    class function DefaultId(Flow: TAudioEndpointFlow; Role: TAudioRole = arMultimedia): string; static;
    function Levels: TAudioEndpointLevels;
    procedure SetChannel(Channel: Cardinal; Level: Single);
    procedure ReadFormat;
    function SupportsPCM(Rate, Channels, Bits: Integer; Floating: Boolean): Boolean;
    property SampleRate: Integer read FRate;
    property Channels: Integer read FChannels;
    property BitsPerSample: Integer read FBits;
    property ChannelMask: Cardinal read FMask;
    property DefaultPeriodUs: Int64 read FDefaultUs;
    property MinimumPeriodUs: Int64 read FMinimumUs;
  end;

implementation

uses Winapi.ActiveX, System.SysUtils, System.Win.ComObj;

function InitCom: Boolean;
var
  HR: HRESULT;
begin
  HR:=CoInitializeEx(nil, COINIT_MULTITHREADED);
  if HR <> RPC_E_CHANGED_MODE then OleCheck(HR);
  Result:=Succeeded(HR);
end;

function Enumerator: IMMDeviceEnumerator;
begin
  OleCheck(CoCreateInstance(CLSID_MMDeviceEnumerator, nil, CLSCTX_ALL, IID_IMMDeviceEnumerator, Result));
end;

class function TAudioDevice.DefaultId(Flow: TAudioEndpointFlow; Role: TAudioRole): string;
var
  Initialized: Boolean;
  D: IMMDevice;
  E: IMMDeviceEnumerator;
  P: PWideChar;
  HR: HRESULT;
begin
  Result:='';
  Initialized:=InitCom;
  try
    E:=Enumerator;
    HR:=E.GetDefaultAudioEndpoint(Ord(Flow), Ord(Role), D);
    if HR = HRESULT($80070490) then Exit;
    OleCheck(HR);
    OleCheck(D.GetId(P));
    try
      Result:=P;
    finally
      CoTaskMemFree(P);
    end;
  finally
    D:=nil;
    E:=nil;
    if Initialized then CoUninitialize;
  end;
end;

constructor TAudioDevice.Create(const Id: string);
var
  U: IUnknown;
begin
  inherited Create;
  FCom:=InitCom;
  OleCheck(Enumerator.GetDevice(PChar(Id), FDevice));
  if Succeeded(FDevice.Activate(IID_IAudioEndpointVolume, CLSCTX_ALL, nil, U)) then
    FVolume:=U as IAudioEndpointVolume;
  if Succeeded(FDevice.Activate(IID_IAudioMeterInformation, CLSCTX_ALL, nil, U)) then
    FMeter:=U as IAudioMeterInformation;
end;

destructor TAudioDevice.Destroy;
begin
  FClient:=nil;
  FMeter:=nil;
  FVolume:=nil;
  FDevice:=nil;
  if FCom then CoUninitialize;
  inherited;
end;

function TAudioDevice.Levels: TAudioEndpointLevels;
var
  B: BOOL;
  N, I: Cardinal;
begin
  Result:=Default(TAudioEndpointLevels);
  Result.Peak:=-1;
  if FMeter <> nil then FMeter.GetPeakValue(Result.Peak);
  if FVolume = nil then Exit;
  OleCheck(FVolume.GetMute(B));
  Result.Muted:=B;
  OleCheck(FVolume.GetMasterVolumeLevelScalar(Result.Volume));
  Result.Available:=True;
  FVolume.QueryHardwareSupport(Result.HardwareMask);
  FVolume.GetVolumeRange(Result.MinDb, Result.MaxDb, Result.StepDb);
  FVolume.GetVolumeStepInfo(Result.Step, Result.StepCount);
  if Succeeded(FVolume.GetChannelCount(N)) then
  begin
    SetLength(Result.Channels, N);
    for I:=1 to N do
      if Failed(FVolume.GetChannelVolumeLevelScalar(I-1, Result.Channels[I-1])) then
        Result.Channels[I-1]:=-1;
  end;
end;

procedure TAudioDevice.SetChannel(Channel: Cardinal; Level: Single);
begin
  if FVolume = nil then raise ENotSupportedException.Create('No endpoint volume control');
  if not ((Level >= 0) and (Level <= 1)) then raise EArgumentOutOfRangeException.Create('Level');
  OleCheck(FVolume.SetChannelVolumeLevelScalar(Channel, Level, nil));
end;

function TAudioDevice.Client: IAudioClient;
var
  U: IUnknown;
begin
  if FClient = nil then
  begin
    OleCheck(FDevice.Activate(IID_IAudioClient, CLSCTX_ALL, nil, U));
    FClient:=U as IAudioClient;
  end;
  Result:=FClient;
end;

procedure TAudioDevice.ReadFormat;
type
  TExtended = packed record
    Wave: TWaveFormatEx;
    ValidBits: Word;
    Mask: Cardinal;
    SubFormat: TGUID;
  end;
  PExtendedFormat = ^TExtended;
var
  F: PWaveFormatEx;
  A, B: Int64;
begin
  OleCheck(Client.GetDevicePeriod(A, B));
  FDefaultUs:=A div 10;
  FMinimumUs:=B div 10;
  OleCheck(Client.GetMixFormat(F));
  try
    FRate:=F.nSamplesPerSec;
    FChannels:=F.nChannels;
    FBits:=F.wBitsPerSample;
    FMask:=0;
    if (F.wFormatTag = WAVE_FORMAT_EXTENSIBLE) and (F.cbSize >= 22) then
      FMask:=PExtendedFormat(F).Mask;
  finally
    CoTaskMemFree(F);
  end;
end;

function TAudioDevice.SupportsPCM(Rate, Channels, Bits: Integer; Floating: Boolean): Boolean;
var
  F: TWaveFormatEx;
  Closest: PWaveFormatEx;
begin
  if (Rate < 1) or (Rate > 768000) or (Channels < 1) or (Channels > 64) or
    not (Bits in [8,16,24,32]) or (Floating and (Bits <> 32)) then Exit(False);
  F:=Default(TWaveFormatEx);
  if Floating then F.wFormatTag:=WAVE_FORMAT_IEEE_FLOAT else F.wFormatTag:=WAVE_FORMAT_PCM;
  F.nSamplesPerSec:=Rate;
  F.nChannels:=Channels;
  F.wBitsPerSample:=Bits;
  F.nBlockAlign:=Channels * (Bits div 8);
  F.nAvgBytesPerSec:=Rate * F.nBlockAlign;
  Closest:=nil;
  Result:=Client.IsFormatSupported(AUDCLNT_SHAREMODE_SHARED, @F, Closest) = S_OK;
  CoTaskMemFree(Closest);
end;

end.
