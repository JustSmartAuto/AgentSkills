@echo off
rem Start TightVNC in application mode inside the current user session.
rem Usage: StartTightVNC-5902.cmd [port]   (default 5902)
setlocal
set PORT=%~1
if "%PORT%"=="" set PORT=5902
echo %DATE% %TIME% start TightVNC %PORT% >> C:\JustSmart\Logs\TightVNC-%PORT%.log
reg add "HKCU\Software\TightVNC\Server" /v RfbPort /t REG_DWORD /d %PORT% /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v HttpPort /t REG_DWORD /d 5802 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v AcceptRfbConnections /t REG_DWORD /d 1 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v AcceptHttpConnections /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v UseVncAuthentication /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v LoopbackOnly /t REG_DWORD /d 0 /f >nul 2>&1
reg add "HKCU\Software\TightVNC\Server" /v DisconnectClients /t REG_DWORD /d 0 /f >nul 2>&1
start "" "C:\Program Files\TightVNC\tvnserver.exe" -run
exit /b 0
