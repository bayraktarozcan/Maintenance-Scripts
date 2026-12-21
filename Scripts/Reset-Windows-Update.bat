@echo off
chcp 65001 >nul 2>&1
setlocal EnableExtensions
set "SCRIPTNAME=Reset-Windows-Update"
set "LOGROOT=Logs"
set "INDEXNAME=index.txt"
set "TSFORMAT=yyyyMMdd_HHmmss"
set "TEXTSCRIPT=..\Tools\Get-ProjectText.ps1"
set "LOGRETENTION=..\Tools\Invoke-LogRetention.ps1"
set "OUTNAME=rwu_out.tmp"
set "SOFTWARE_DISTRIBUTION=%SystemRoot%\SoftwareDistribution"
set "CATROOT2=%SystemRoot%\System32\catroot2"
set "SVC_WUA=wuauserv"
set "SVC_BITS=bits"
set "SVC_MSI=msiserver"
set "SVC_CRYPT=cryptSvc"
set "USOCLIENT=UsoClient"
set "USO_SCAN=StartScan"
set "PSEXE=powershell"
set "PW7=%LOCALAPPDATA%\Microsoft\WindowsApps\pwsh.exe"
if not exist "%PW7%" set "PW7="
if defined PW7 "%PW7%" -NoProfile -Command "exit 0" >nul 2>&1
if defined PW7 if not errorlevel 1 set "PSEXE=%PW7%"
if "%PSEXE%"=="powershell" where pwsh.exe >nul 2>&1
if "%PSEXE%"=="powershell" if not errorlevel 1 pwsh -NoProfile -Command "exit 0" >nul 2>&1
if "%PSEXE%"=="powershell" if not errorlevel 1 set "PSEXE=pwsh"
rem Language: English by default; Scripts\Config.ini with Language=TR switches it.
set "PROJLANG=EN"
set "PROJDIR=%~dp0"
set "LANGFILE=%TEMP%\lang_%RANDOM%.txt"
"%PSEXE%" -NoProfile -Command ". (Join-Path $env:PROJDIR '%TEXTSCRIPT%'); $null = Initialize-ProjectLanguageConfig"
"%PSEXE%" -NoProfile -Command ". (Join-Path $env:PROJDIR '%TEXTSCRIPT%'); Get-ProjectLanguage" > "%LANGFILE%" 2>nul
set /p PROJLANG=<"%LANGFILE%"
del "%LANGFILE%" >nul 2>&1
if /i not "%PROJLANG%"=="TR" set "PROJLANG=EN"
set "TSFILE=%TEMP%\ts_%RANDOM%.txt"
"%PSEXE%" -NoProfile -Command "Get-Date -Format %TSFORMAT%" > "%TSFILE%"
set /p TS=<"%TSFILE%"
del "%TSFILE%" >nul 2>&1
if not defined TS set "TS=notime"
for %%I in ("%~dp0..\%LOGROOT%\%SCRIPTNAME%") do set "LOGDIR=%%~fI"
if not exist "%LOGDIR%" mkdir "%LOGDIR%" >nul 2>&1
if not exist "%LOGDIR%" set "LOGDIR=%TEMP%\%SCRIPTNAME%"
if not exist "%LOGDIR%" mkdir "%LOGDIR%" >nul 2>&1
if not exist "%LOGDIR%\Old-Logs" mkdir "%LOGDIR%\Old-Logs" >nul 2>&1
"%PSEXE%" -NoProfile -File "%~dp0%LOGRETENTION%" -LogDir "%LOGDIR%" >nul 2>&1
set "LOG=%LOGDIR%\%SCRIPTNAME%_%TS%.txt"
"%PSEXE%" -NoProfile -Command "[System.IO.File]::WriteAllBytes($env:LOG, @(0xEF,0xBB,0xBF))" >nul 2>&1
set "INDEX=%LOGDIR%\%INDEXNAME%"
if not exist "%INDEX%" >>"%INDEX%" echo Script: %SCRIPTNAME% - Dir: %LOGDIR% - Created: %TS%
>>"%INDEX%" echo %TS% %LOG%
rem Visible text: English first; the Turkish line applies when PROJLANG=TR.
set "MSG_INDEX=Index:"
if /i "%PROJLANG%"=="TR" set "MSG_INDEX=Dizin:"
set "MSG_FAILED=Failed steps:"
if /i "%PROJLANG%"=="TR" set "MSG_FAILED=Başarısız adımlar:"
set "MSG_EXITCODE=Exit code:"
if /i "%PROJLANG%"=="TR" set "MSG_EXITCODE=Çıkış kodu:"
set "MSG_LOG=Log:"
if /i "%PROJLANG%"=="TR" set "MSG_LOG=Günlük:"
set "MSG_LANGHINT=Language: %PROJLANG%; Change: open %PROJDIR%Config.ini and set Language=EN or TR; Parameters: none"
if /i "%PROJLANG%"=="TR" set "MSG_LANGHINT=Dil: %PROJLANG%; Değiştirme: %PROJDIR%Config.ini dosyasını açıp Language=EN veya TR yazın; Parametreler: yok"
echo %MSG_INDEX% %INDEX%
>>"%LOG%" echo %MSG_INDEX% %INDEX%
echo %MSG_LANGHINT%
>>"%LOG%" echo %MSG_LANGHINT%
set "OUT=%TEMP%\%OUTNAME%"
set "EXITCODE=0"
set /a FAILCOUNT=0

echo.
echo. >> "%LOG%"
echo ^> (1/13) net stop %SVC_WUA%
>>"%LOG%" echo ^> (1/13) net stop %SVC_WUA%
net stop %SVC_WUA% > "%OUT%" 2>&1
set "S1_RC=%ERRORLEVEL%"
if not "%S1_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (2/13) net stop %SVC_BITS%
>>"%LOG%" echo ^> (2/13) net stop %SVC_BITS%
net stop %SVC_BITS% > "%OUT%" 2>&1
set "S2_RC=%ERRORLEVEL%"
if not "%S2_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (3/13) net stop %SVC_MSI%
>>"%LOG%" echo ^> (3/13) net stop %SVC_MSI%
net stop %SVC_MSI% > "%OUT%" 2>&1
set "S3_RC=%ERRORLEVEL%"
if not "%S3_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (4/13) net stop %SVC_CRYPT%
>>"%LOG%" echo ^> (4/13) net stop %SVC_CRYPT%
net stop %SVC_CRYPT% > "%OUT%" 2>&1
set "S4_RC=%ERRORLEVEL%"
if not "%S4_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (5/13) del /f /s /q "%SOFTWARE_DISTRIBUTION%\*.*"
>>"%LOG%" echo ^> (5/13) del /f /s /q "%SOFTWARE_DISTRIBUTION%\*.*"
del /f /s /q "%SOFTWARE_DISTRIBUTION%\*.*" > "%OUT%" 2>&1
set "S5_RC=%ERRORLEVEL%"
if not "%S5_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (6/13) for /d %%I in ("%SOFTWARE_DISTRIBUTION%\*") do rd /s /q "%%I"
>>"%LOG%" echo ^> (6/13) for /d %%I in ("%SOFTWARE_DISTRIBUTION%\*") do rd /s /q "%%I"
for /d %%I in ("%SOFTWARE_DISTRIBUTION%\*") do rd /s /q "%%I" > "%OUT%" 2>&1
set "S6_RC=%ERRORLEVEL%"
if not "%S6_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (7/13) del /f /s /q "%CATROOT2%\*.*"
>>"%LOG%" echo ^> (7/13) del /f /s /q "%CATROOT2%\*.*"
del /f /s /q "%CATROOT2%\*.*" > "%OUT%" 2>&1
set "S7_RC=%ERRORLEVEL%"
if not "%S7_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (8/13) for /d %%I in ("%CATROOT2%\*") do rd /s /q "%%I"
>>"%LOG%" echo ^> (8/13) for /d %%I in ("%CATROOT2%\*") do rd /s /q "%%I"
for /d %%I in ("%CATROOT2%\*") do rd /s /q "%%I" > "%OUT%" 2>&1
set "S8_RC=%ERRORLEVEL%"
if not "%S8_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (9/13) net start %SVC_WUA%
>>"%LOG%" echo ^> (9/13) net start %SVC_WUA%
net start %SVC_WUA% > "%OUT%" 2>&1
set "S9_RC=%ERRORLEVEL%"
if not "%S9_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (10/13) net start %SVC_BITS%
>>"%LOG%" echo ^> (10/13) net start %SVC_BITS%
net start %SVC_BITS% > "%OUT%" 2>&1
set "S10_RC=%ERRORLEVEL%"
if not "%S10_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (11/13) net start %SVC_CRYPT%
>>"%LOG%" echo ^> (11/13) net start %SVC_CRYPT%
net start %SVC_CRYPT% > "%OUT%" 2>&1
set "S11_RC=%ERRORLEVEL%"
if not "%S11_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (12/13) net start %SVC_MSI%
>>"%LOG%" echo ^> (12/13) net start %SVC_MSI%
net start %SVC_MSI% > "%OUT%" 2>&1
set "S12_RC=%ERRORLEVEL%"
if not "%S12_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
echo ^> (13/13) %USOCLIENT% %USO_SCAN%
>>"%LOG%" echo ^> (13/13) %USOCLIENT% %USO_SCAN%
%USOCLIENT% %USO_SCAN% > "%OUT%" 2>&1
set "S13_RC=%ERRORLEVEL%"
if not "%S13_RC%"=="0" set /a FAILCOUNT+=1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"

del "%OUT%" >nul 2>&1
echo %MSG_FAILED% %FAILCOUNT%
>>"%LOG%" echo %MSG_FAILED% %FAILCOUNT%
if %FAILCOUNT% GTR 0 set "EXITCODE=1"
echo %MSG_EXITCODE% %EXITCODE%
>>"%LOG%" echo %MSG_EXITCODE% %EXITCODE%
echo.
echo %MSG_LOG% %LOG%
>>"%LOG%" echo %MSG_LOG% %LOG%
echo.
>>"%LOG%" echo.
"%PSEXE%" -NoProfile -File "%~dp0%LOGRETENTION%" -LogDir "%LOGDIR%" >>"%LOG%" 2>&1
pause
exit /b %EXITCODE%
