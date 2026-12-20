program ListSessions;

{$APPTYPE CONSOLE}

uses System.SysUtils, TAudio.Session;

var
  Session: TAudioSessionInfo;
begin
  for Session in TAudioSession.Enumerate do
    Writeln(Format('%7d %-24s %3.0f%% mute=%s peak=%.3f %s', [Session.ProcessId,
      Session.ProcessName, Session.Volume * 100, BoolToStr(Session.Muted, True),
      Session.Peak, Session.DisplayName]));
end.
