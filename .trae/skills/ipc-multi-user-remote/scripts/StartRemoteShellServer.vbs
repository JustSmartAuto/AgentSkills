' Start the HTTP shell server for the current interactive user, hidden, on a free port.
' Launch with: wscript.exe //B "C:\JustSmart\Scripts\RemoteShell\StartRemoteShellServer.vbs"
' Ports 10023-10040 avoid the admin instance on 10022. Actual port is written to server.log.
Option Explicit
Dim fso, sh, exePath, logPath, port, p
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
exePath = "C:\JustSmart\Scripts\RemoteShell\http_shell_cli_vnc_server.exe"
logPath = "C:\JustSmart\Scripts\RemoteShell\server.log"

port = 0
For p = 10023 To 10040
  If Not IsListening(p) Then
    port = p
    Exit For
  End If
Next

If port = 0 Then
  AppendLog "no free port in 10023-10040, abort"
  WScript.Quit 1
End If

AppendLog "start port=" & port & " user=" & sh.ExpandEnvironmentStrings("%USERNAME%")
sh.Run """" & exePath & """ -role server -host 0.0.0.0 -port " & port, 0, False
AppendLog "launched port=" & port
WScript.Quit 0

Sub AppendLog(msg)
  On Error Resume Next
  Dim f
  Set f = fso.OpenTextFile(logPath, 8, True)
  f.WriteLine Now & "  " & msg
  f.Close
  On Error GoTo 0
End Sub

Function IsListening(p)
  Dim svc, col
  IsListening = False
  On Error Resume Next
  Set svc = GetObject("winmgmts:\\.\root\StandardCimv2")
  Set col = svc.ExecQuery("SELECT * FROM MSFT_NetTCPConnection WHERE LocalPort=" & p & " AND State=2")
  If Err.Number = 0 Then
    If col.Count > 0 Then IsListening = True
  End If
  On Error GoTo 0
End Function
