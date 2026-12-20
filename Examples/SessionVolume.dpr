program SessionVolume;

{$APPTYPE CONSOLE}

uses System.SysUtils, TAudio.Session;

var
  Changed: Integer;
begin
  if ParamCount <> 2 then
  begin
    Writeln('SessionVolume <app.exe> <0..100|mute|unmute>');
    Halt(2);
  end;
  if SameText(ParamStr(2), 'mute') or SameText(ParamStr(2), 'unmute') then
    Changed:=TAudioSession.SetMute(ParamStr(1), SameText(ParamStr(2), 'mute'))
  else
    Changed:=TAudioSession.SetVolume(ParamStr(1), StrToInt(ParamStr(2)) / 100);
  Writeln(Changed, ' sessions changed');
  if Changed = 0 then ExitCode:=1;
end.
