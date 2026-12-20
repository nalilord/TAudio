unit TAudio.Spectrum;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$MINFPCONSTPREC 64}{$ENDIF}
{$POINTERMATH ON}

interface

uses SysUtils;

type
  // Periodic Hann window, one-sided linear peak amplitudes including DC and Nyquist.
  TAudioSpectrum = class
  private
    FRate, N: Integer;
    Re, Im, Window, FBins: TArray<Double>;
  public
    constructor Create(Rate, Size: Integer);
    procedure Analyze(Data: PSingle; Channels: Integer = 1; Channel: Integer = 0);
    function BandPeak(LowHz, HighHz: Double): Double;
    property Bins: TArray<Double> read FBins;
  end;

implementation

uses Math;

constructor TAudioSpectrum.Create(Rate, Size: Integer);
var
  I: Integer;
begin
  inherited Create;
  if (Rate <= 0) or (Size < 4) or (Size > 1048576) or ((Size and (Size-1)) <> 0) then
    raise EArgumentException.Create('FFT size must be a power of two from 4 to 1048576');
  FRate:=Rate;
  N:=Size;
  SetLength(Re, N);
  SetLength(Im, N);
  SetLength(Window, N);
  SetLength(FBins, N div 2 + 1);
  for I:=0 to N-1 do Window[I]:=0.5-0.5*Cos(2*Pi*I/N);
end;

procedure TAudioSpectrum.Analyze(Data: PSingle; Channels, Channel: Integer);
var
  I, J, K, Span, Half, Bit: Integer;
  C, S, X, Y: Double;
begin
  if (Data = nil) or (Channel < 0) or (Channel >= Channels) then raise ERangeError.Create('FFT channel');
  J:=0;
  for I:=0 to N-1 do
  begin
    Re[J]:=Data[Channel]*Window[I];
    Im[J]:=0;
    Inc(Data, Channels);
    Bit:=N shr 1;
    while (J and Bit) <> 0 do
    begin
      J:=J xor Bit;
      Bit:=Bit shr 1;
    end;
    J:=J xor Bit;
  end;
  Span:=2;
  while Span <= N do
  begin
    Half:=Span div 2;
    for K:=0 to Half-1 do
    begin
      C:=Cos(-2*Pi*K/Span);
      S:=Sin(-2*Pi*K/Span);
      I:=K;
      while I < N do
      begin
        J:=I+Half;
        X:=C*Re[J]-S*Im[J];
        Y:=S*Re[J]+C*Im[J];
        Re[J]:=Re[I]-X;
        Im[J]:=Im[I]-Y;
        Re[I]:=Re[I]+X;
        Im[I]:=Im[I]+Y;
        Inc(I, Span);
      end;
    end;
    Span:=Span*2;
  end;
  for I:=0 to N div 2 do FBins[I]:=Sqrt(Sqr(Re[I])+Sqr(Im[I]))*4/N;
  FBins[0]:=FBins[0]/2;
  FBins[N div 2]:=FBins[N div 2]/2;
end;

function TAudioSpectrum.BandPeak(LowHz, HighHz: Double): Double;
var
  I: Integer;
begin
  Result:=0;
  for I:=Ceil(Max(0.0, LowHz)*N/FRate) to Floor(Min(FRate/2, HighHz)*N/FRate) do
    Result:=Max(Result, FBins[I]);
end;

end.
