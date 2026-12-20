unit TAudio.Scene;

{$IFDEF FPC}{$MODE DELPHI}{$H+}{$ENDIF}

interface

uses Classes, SysUtils, TAudio.Mixer;

type
  // Save with the graph stopped. Restore validates all names and parameters
  // before changing the first input. Device selections are application-owned.
  TAudioScene = record
    class procedure Save(Mixer: TAudioMixer; const Path: string; Devices: TStrings = nil); static;
    class procedure Load(Mixer: TAudioMixer; const Path: string; Devices: TStrings = nil); static;
  end;

implementation

uses Math;

function Numbers: TFormatSettings;
begin
  {$IFDEF FPC}Result:=DefaultFormatSettings;{$ELSE}Result:=TFormatSettings.Create;{$ENDIF}
  Result.DecimalSeparator:='.';
  Result.ThousandSeparator:=#0;
end;

class procedure TAudioScene.Save(Mixer: TAudioMixer; const Path: string; Devices: TStrings);
var
  Lines: TStringList;
  I, B: Integer;
  Input: TAudioMixerInput;
  Format: TFormatSettings;
begin
  Lines:=TStringList.Create;
  try
    Format:=Numbers;
    Lines.Add('TAudio Scene 1');
    Lines.Add(IntToStr(Mixer.BusCount));
    Lines.Add(IntToStr(Mixer.InputCount));
    Lines.Add(IntToStr(Ord(Mixer.BalanceLaw)));
    for I:=0 to Mixer.InputCount-1 do
    begin
      Input:=Mixer.Inputs[I];
      if (Pos(#10, Input.Name) > 0) or (Pos(#13, Input.Name) > 0) then
        raise EArgumentException.Create('A scene input name must fit on one line');
      Lines.Add(Input.Name);
      Lines.Add(FloatToStr(Input.Gain, Format));
      Lines.Add(FloatToStr(Input.ActiveGain, Format));
      Lines.Add(FloatToStr(Input.Balance, Format));
      Lines.Add(IntToStr(Ord(Input.Muted)));
      Lines.Add(IntToStr(Int64(Input.BusMask)));
      for B:=0 to Mixer.BusCount-1 do Lines.Add(FloatToStr(Input.BusGain(B), Format));
    end;
    if Devices <> nil then Lines.AddStrings(Devices);
    Lines.SaveToFile(Path, TEncoding.UTF8);
  finally
    Lines.Free;
  end;
end;

class procedure TAudioScene.Load(Mixer: TAudioMixer; const Path: string; Devices: TStrings);
type
  TSettings = record
    Gain, Active, Balance: Double;
    Muted: Boolean;
    Mask: Cardinal;
    Sends: TArray<Double>;
  end;
var
  Lines: TStringList;
  Settings: array of TSettings;
  Law: TAudioBalanceLaw;
  Index, I, B: Integer;
  Format: TFormatSettings;

  function Next: string;
  begin
    if Index >= Lines.Count then raise EConvertError.Create('Incomplete scene');
    Result:=Lines[Index];
    Inc(Index);
  end;

  function Number(Limit: Int64): Int64;
  begin
    Result:=StrToInt64(Next);
    if (Result < 0) or (Result > Limit) then raise EConvertError.Create('Scene value out of range');
  end;

  function Level(UnitRange: Boolean): Double;
  begin
    Result:=StrToFloat(Next, Format);
    if IsNan(Result) or IsInfinite(Result) or (Result < 0) or (UnitRange and (Result > 1)) then
      raise EConvertError.Create('Invalid scene level');
  end;

begin
  Lines:=TStringList.Create;
  try
    Lines.LoadFromFile(Path, TEncoding.UTF8);
    Format:=Numbers;
    Index:=0;
    if (Next <> 'TAudio Scene 1') or (Number(MaxInt) <> Mixer.BusCount) or
      (Number(MaxInt) <> Mixer.InputCount) then raise EConvertError.Create('Scene layout mismatch');
    Law:=TAudioBalanceLaw(Number(Ord(High(TAudioBalanceLaw))));
    SetLength(Settings, Mixer.InputCount);
    for I:=0 to High(Settings) do
    begin
      if Next <> Mixer.Inputs[I].Name then raise EConvertError.Create('Scene input mismatch');
      Settings[I].Gain:=Level(False);
      Settings[I].Active:=Level(True);
      Settings[I].Balance:=Level(True);
      Settings[I].Muted:=Number(1) = 1;
      Settings[I].Mask:=Number(High(Cardinal));
      SetLength(Settings[I].Sends, Mixer.BusCount);
      for B:=0 to Mixer.BusCount-1 do Settings[I].Sends[B]:=Level(False);
    end;
    Mixer.BalanceLaw:=Law;
    for I:=0 to High(Settings) do
    begin
      Mixer.Inputs[I].Gain:=Settings[I].Gain;
      Mixer.Inputs[I].ActiveGain:=Settings[I].Active;
      Mixer.Inputs[I].Balance:=Settings[I].Balance;
      Mixer.Inputs[I].Muted:=Settings[I].Muted;
      Mixer.Inputs[I].SetBusSends(Settings[I].Mask, Settings[I].Sends);
    end;
    if Devices <> nil then
    begin
      Devices.Clear;
      while Index < Lines.Count do Devices.Add(Next);
    end;
  finally
    Lines.Free;
  end;
end;

end.
