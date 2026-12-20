program NowPlaying;
{$APPTYPE CONSOLE}
uses System.SysUtils, TAudio.MediaSession;
var
  Manager: TAudioMediaSessionManager;
  Session: TAudioMediaSession;
begin
  Manager:=TAudioMediaSessionManager.Create;
  try
    Manager.Start;
    for Session in Manager.Sessions do
      Writeln(Session.AppId, ' ', Session.Artist, ' - ', Session.Title, ' ', Session.PositionUs div 1000000, 's');
    Session:=Default(TAudioMediaSession);
  finally
    Manager.Free;
  end;
end.
