@echo off
chcp 65001 >nul 2>&1
setlocal EnableExtensions
set "SCRIPTNAME=Brave-Internal-Nightly-Updater"
set "LOGROOT=Logs"
set "INDEXNAME=index.txt"
set "TSFORMAT=yyyyMMdd_HHmmss"
set "TEXTSCRIPT=..\Tools\Get-ProjectText.ps1"
set "LOGRETENTION=..\Tools\Invoke-LogRetention.ps1"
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
rem Visible text: English first; the Turkish line applies when PROJLANG=TR.
set "MSG_LOGFAIL=[ERROR] Log folder could not be created:"
if /i "%PROJLANG%"=="TR" set "MSG_LOGFAIL=[HATA] Günlük klasörü oluşturulamadı:"
set "MSG_LOGFAIL_HINT=Nothing was downloaded or installed. Check folder permissions."
if /i "%PROJLANG%"=="TR" set "MSG_LOGFAIL_HINT=Hiçbir şey indirilmedi veya kurulmadı. Klasör izinlerini denetleyin."
for %%I in ("%~dp0..\%LOGROOT%\%SCRIPTNAME%") do set "LOGDIR=%%~fI"
if not exist "%LOGDIR%" mkdir "%LOGDIR%" >nul 2>&1
if not exist "%LOGDIR%" (
    echo %MSG_LOGFAIL%
    echo         %LOGDIR%
    echo         %MSG_LOGFAIL_HINT%
    exit /b 1
)
if not exist "%LOGDIR%\Old-Logs" mkdir "%LOGDIR%\Old-Logs" >nul 2>&1
"%PSEXE%" -NoProfile -File "%~dp0%LOGRETENTION%" -LogDir "%LOGDIR%" >nul 2>&1
set "TSFILE=%TEMP%\ts_%RANDOM%.txt"
"%PSEXE%" -NoProfile -Command "Get-Date -Format %TSFORMAT%" > "%TSFILE%"
set /p TS=<"%TSFILE%"
del "%TSFILE%" >nul 2>&1
if not defined TS set "TS=notime"
set "LOG=%LOGDIR%\%SCRIPTNAME%_%TS%.txt"
"%PSEXE%" -NoProfile -Command "[System.IO.File]::WriteAllBytes($env:LOG, @(0xEF,0xBB,0xBF))" >nul 2>&1
set "INDEX=%LOGDIR%\%INDEXNAME%"
if not exist "%INDEX%" >>"%INDEX%" echo Script: %SCRIPTNAME% - Dir: %LOGDIR% - Created: %TS%
>>"%INDEX%" echo %TS% %LOG%
set "MSG_INDEX=Index:"
if /i "%PROJLANG%"=="TR" set "MSG_INDEX=Dizin:"
set "MSG_EXITCODE=Exit code:"
if /i "%PROJLANG%"=="TR" set "MSG_EXITCODE=Çıkış kodu:"
set "MSG_LOG=Log:"
if /i "%PROJLANG%"=="TR" set "MSG_LOG=Günlük:"
echo %MSG_INDEX% %INDEX%
>>"%LOG%" echo %MSG_INDEX% %INDEX%
set "EXITCODE=0"
set "SCRIPT=%~dp0..\Tools\%SCRIPTNAME%.ps1"
rem Echo the header without a dangling space when no argument was given.
set "RUNARGS=%*"
if defined RUNARGS set "RUNARGS= %RUNARGS%"
echo.
>>"%LOG%" echo.
echo ^> %SCRIPTNAME%.ps1%RUNARGS%
>>"%LOG%" echo ^> %SCRIPTNAME%.ps1%RUNARGS%
"%PSEXE%" -NoProfile -File "%SCRIPT%" -LogPath "%LOG%" %*
set "EXITCODE=%ERRORLEVEL%"
echo.
>>"%LOG%" echo.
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
