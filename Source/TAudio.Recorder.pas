unit TAudio.Recorder;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}
{$POINTERMATH ON}

interface

uses Classes, SysUtils, TAudio.Silence;

type
  // Interleaved float32 WAV. A reserved JUNK chunk becomes ds64 on promotion.
  TAudioRecorder = class
  private
    FFile: TFileStream;
    FPath: string;
    FRate, FChannels, FPart: Integer;
    FFrames, FPartFrames, FSplitFrames: Int64;
    FForceRF64: Boolean;
    procedure BeginPart;
    procedure Header;
  public
    constructor Create(const Path: string; Rate, Channels: Integer;
      SplitFrames: Int64 = 0; ForceRF64: Boolean = False);
    destructor Destroy; override;
    procedure Write(Data: PSingle; Count: Integer);
    procedure Close;
    property Frames: Int64 read FFrames;
    property Part: Integer read FPart;
    property Channels: Integer read FChannels;
    property SampleRate: Integer read FRate;
  end;

  // Detect sound on a recording thread. The first active frame opens a file,
  // the last frame of the hold interval closes it, even inside a block.
  TAudioTriggeredRecorder = class
  private
    FDetector: TAudioSilence;
    FWriter: TAudioRecorder;
    FPath: string;
    FRate, FChannels, FClips, FStart: Integer;
    FBase: Int64;
    FData: PSingle;
    procedure BeginClip(Sender: TObject);
    procedure EndClip(Sender: TObject);
    procedure FlushUntil(Stop: Integer);
  public
    constructor Create(const Path: string; Rate, Channels: Integer;
      ThresholdDb: Double = -50; HoldMs: Double = 500; HysteresisDb: Double = 3);
    destructor Destroy; override;
    procedure Write(Data: PSingle; Count: Integer);
    procedure Close;
    property Clips: Integer read FClips;
  end;

implementation

uses Math;

type
  TTag = array[0..3] of AnsiChar;
  TWaveHeader = packed record
    Riff: TTag;
    RiffSize: Cardinal;
    Wave, Reserve: TTag;
    ReserveSize: Cardinal;
    LargeSize, LargeData, SampleCount: Int64;
    TableLength: Cardinal;
    Fmt: TTag;
    FormatSize: Cardinal;
    Encoding, Channels: Word;
    Rate, BytesPerSecond: Cardinal;
    Align, Bits: Word;
    Fact: TTag;
    FactSize, Samples: Cardinal;
    Data: TTag;
    DataSize: Cardinal;
  end;

constructor TAudioRecorder.Create(const Path: string; Rate, Channels: Integer;
  SplitFrames: Int64; ForceRF64: Boolean);
begin
  inherited Create;
  if (Channels < 1) or (Channels > 64) or (Rate < 1) or (Rate > 768000) or
     (SplitFrames < 0) then raise ERangeError.Create('Invalid recording format or split interval');
  FPath:=Path;
  FRate:=Rate;
  FChannels:=Channels;
  FSplitFrames:=SplitFrames;
  FForceRF64:=ForceRF64;
  BeginPart;
end;

destructor TAudioRecorder.Destroy;
begin
  Close;
  inherited;
end;

procedure TAudioRecorder.BeginPart;
var
  Name: string;
begin
  Inc(FPart);
  Name:=FPath;
  if FPart > 1 then
    Name:=ChangeFileExt(FPath, Format('.%.4d', [FPart]) + ExtractFileExt(FPath));
  FPartFrames:=0;
  FFile:=TFileStream.Create(Name, fmCreate);
  Header;
end;

procedure TAudioRecorder.Header;
var
  H: TWaveHeader;
  Bytes, Size: Int64;
begin
  H:=Default(TWaveHeader);
  Bytes:=FPartFrames * FChannels * 4;
  Size:=Bytes + SizeOf(H) - 8;
  H.Wave:='WAVE';
  H.ReserveSize:=28;
  if FForceRF64 or (Size >= High(Cardinal)) then
  begin
    H.Riff:='RF64';
    H.Reserve:='ds64';
    H.LargeSize:=Size;
    H.LargeData:=Bytes;
    H.SampleCount:=FPartFrames;
    H.RiffSize:=High(Cardinal);
    H.DataSize:=High(Cardinal);
  end
  else
  begin
    H.Riff:='RIFF';
    H.Reserve:='JUNK';
    H.RiffSize:=Size;
    H.DataSize:=Bytes;
  end;
  H.Fmt:='fmt ';
  H.FormatSize:=16;
  H.Encoding:=3;
  H.Channels:=FChannels;
  H.Rate:=FRate;
  H.Align:=4 * FChannels;
  H.BytesPerSecond:=FRate * H.Align;
  H.Bits:=32;
  H.Fact:='fact';
  H.FactSize:=4;
  H.Samples:=Min(FPartFrames, Int64(High(Cardinal)));
  H.Data:='data';
  FFile.Position:=0;
  FFile.WriteBuffer(H, SizeOf(H));
end;

procedure TAudioRecorder.Write(Data: PSingle; Count: Integer);
var
  N: Integer;
begin
  if FFile = nil then raise EStreamError.Create('Recording is closed');
  if (Count < 0) or ((Count > 0) and (Data = nil)) then raise ERangeError.Create('Invalid recording block');
  while Count > 0 do
  begin
    N:=Min(Count, 1048576);
    if FSplitFrames > 0 then
    begin
      if FPartFrames = FSplitFrames then
      begin
        Close;
        BeginPart;
      end;
      N:=Min(Int64(N), FSplitFrames - FPartFrames);
    end;
    FFile.WriteBuffer(Data^, N * FChannels * 4);
    Inc(Data, N * FChannels);
    Inc(FPartFrames, N);
    Inc(FFrames, N);
    Dec(Count, N);
  end;
end;

procedure TAudioRecorder.Close;
begin
  if FFile = nil then Exit;
  try
    Header;
  finally
    FreeAndNil(FFile);
  end;
end;

constructor TAudioTriggeredRecorder.Create(const Path: string; Rate, Channels: Integer;
  ThresholdDb, HoldMs, HysteresisDb: Double);
begin
  inherited Create;
  FRate:=Rate;
  FChannels:=Channels;
  FPath:=Path;
  FDetector:=TAudioSilence.Create(Rate, Channels, ThresholdDb, HoldMs, HysteresisDb);
  FDetector.OnSound:=BeginClip;
  FDetector.OnSilence:=EndClip;
end;

destructor TAudioTriggeredRecorder.Destroy;
begin
  FWriter.Free;
  FDetector.Free;
  inherited;
end;

procedure TAudioTriggeredRecorder.BeginClip(Sender: TObject);
var
  Name: string;
begin
  Name:=ChangeFileExt(FPath, Format('.%.4d', [FClips+1]) + ExtractFileExt(FPath));
  FWriter:=TAudioRecorder.Create(Name, FRate, FChannels);
  Inc(FClips);
  FStart:=FDetector.Position-FBase;
end;

procedure TAudioTriggeredRecorder.FlushUntil(Stop: Integer);
begin
  if (FWriter <> nil) and (Stop > FStart) then
    FWriter.Write(@FData[FStart*FChannels], Stop-FStart);
end;

procedure TAudioTriggeredRecorder.EndClip(Sender: TObject);
begin
  FlushUntil(FDetector.Position-FBase+1);
  FreeAndNil(FWriter);
end;

procedure TAudioTriggeredRecorder.Write(Data: PSingle; Count: Integer);
begin
  if (Count < 0) or ((Count > 0) and (Data = nil)) or (Count > MaxInt div FChannels) then
    raise ERangeError.Create('Invalid trigger block');
  FBase:=FDetector.Position;
  FStart:=0;
  FData:=Data;
  try
    FDetector.Process(Data, Count);
    FlushUntil(Count);
  finally
    FData:=nil;
  end;
end;

procedure TAudioTriggeredRecorder.Close;
begin
  FreeAndNil(FWriter);
  FDetector.Reset;
end;

end.
