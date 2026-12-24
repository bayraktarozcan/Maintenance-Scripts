@echo off
chcp 65001 >nul 2>&1
setlocal EnableExtensions
set "SCRIPTNAME=WinGet-Upgrade"
set "LOGROOT=Logs"
set "INDEXNAME=index.txt"
set "TSFORMAT=yyyyMMdd_HHmmss"
set "TEXTSCRIPT=..\Tools\Get-ProjectText.ps1"
set "LOGRETENTION=..\Tools\Invoke-LogRetention.ps1"
set "STREAMHELPER=..\Tools\Invoke-StreamedCommand.ps1"
set "OUT_PREFIX=wug_sc_"
set "WINGET=winget"
set "UPGRADE_ARGS=--all --include-unknown --accept-source-agreements --accept-package-agreements"
set "PIN_ARGS=--exact --blocking"
set "ICUE_FAMILY=Corsair.iCUE"
set "ICUE_PINNED=%ICUE_FAMILY%.5"
set "ICUE_OTHER_MAJORS=3 4 6 7 8 9"
set "EXITCODE=0"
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
set "MSG_SOURCE=Downloading: winget source metadata..."
if /i "%PROJLANG%"=="TR" set "MSG_SOURCE=İndiriliyor: winget kaynak bilgileri..."
set "MSG_CHECK=Checking for available winget packages..."
if /i "%PROJLANG%"=="TR" set "MSG_CHECK=Kullanılabilir winget paketleri denetleniyor..."
set "MSG_RESULT_UPDATED=Updates applied"
if /i "%PROJLANG%"=="TR" set "MSG_RESULT_UPDATED=Güncellemeler uygulandı"
set "MSG_RESULT_INCOMPLETE=winget upgrade did not complete"
if /i "%PROJLANG%"=="TR" set "MSG_RESULT_INCOMPLETE=winget upgrade tamamlanmadı"
set "MSG_RESULT_NONE=No updates available"
if /i "%PROJLANG%"=="TR" set "MSG_RESULT_NONE=Kullanılabilir güncelleme yok"
set "MSG_RESULT_NOAPPLY=No updates applied"
if /i "%PROJLANG%"=="TR" set "MSG_RESULT_NOAPPLY=Hiçbir güncelleme uygulanmadı"
set "MSG_PIN_FAILED=iCUE pin did not complete; winget upgrade skipped"
if /i "%PROJLANG%"=="TR" set "MSG_PIN_FAILED=iCUE sabitlemesi tamamlanmadı; winget yükseltmesi atlandı"
set "MSG_HELPER_MISSING=Required helper not found:"
if /i "%PROJLANG%"=="TR" set "MSG_HELPER_MISSING=Gerekli yardımcı bulunamadı:"
set "MSG_STEP1_EXIT=Step 1 exit code:"
if /i "%PROJLANG%"=="TR" set "MSG_STEP1_EXIT=1. adım çıkış kodu:"
set "MSG_STEP2_EXIT=Step 2 exit code:"
if /i "%PROJLANG%"=="TR" set "MSG_STEP2_EXIT=2. adım çıkış kodu:"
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
set "OUT=%TEMP%\%OUT_PREFIX%%RANDOM%_%RANDOM%.tmp"
set "S1_RC=SKIPPED"
set "S2_RC=SKIPPED"
if exist "%~dp0%STREAMHELPER%" goto :HelperReady
echo %MSG_HELPER_MISSING% %STREAMHELPER%
>>"%LOG%" echo %MSG_HELPER_MISSING% %STREAMHELPER%
set "EXITCODE=1"
goto :Finish
:HelperReady
echo.
echo. >> "%LOG%"
echo ^> (1/2) %WINGET% source update
>>"%LOG%" echo ^> (1/2) %WINGET% source update
echo %MSG_SOURCE%
>>"%LOG%" echo %MSG_SOURCE%
del "%OUT%" >nul 2>&1
"%PSEXE%" -NoProfile -File "%~dp0%STREAMHELPER%" -FilePath "%WINGET%" -Arguments "source update" -OutputPath "%OUT%"
set "S1_RC=%ERRORLEVEL%"
if not "%S1_RC%"=="0" set "EXITCODE=1"
if exist "%OUT%" type "%OUT%" >> "%LOG%" 2>&1
echo.
echo. >> "%LOG%"
echo.
echo. >> "%LOG%"
rem Exempt the Corsair iCUE family from winget upgrades: the iCUE 5 installer
rem crashed with exit code 3221226525 (0xC000041D) in the September and
rem November 2026 runs. Each iCUE major is its own package Id (Corsair.iCUE.3,
rem .4, .5 today), so a pin on .5 alone would miss a future major. Pin add
rem only works for installed packages and exits 0 when the pin already
rem exists, so ensure every plausible family Id here: the installed .5 stays
rem visible in the log, the absent or future Ids are pinned silently and a
rem manually installed future major is blocked before --all can attempt it.
echo ^> %WINGET% pin add %ICUE_FAMILY%.* --blocking (exempt: installer crash 0xC000041D)
>>"%LOG%" echo ^> %WINGET% pin add %ICUE_FAMILY%.* --blocking (exempt: installer crash 0xC000041D)
del "%OUT%" >nul 2>&1
"%PSEXE%" -NoProfile -File "%~dp0%STREAMHELPER%" -FilePath "%WINGET%" -Arguments "pin add --id %ICUE_PINNED% %PIN_ARGS%" -OutputPath "%OUT%"
set "PIN_RC=%ERRORLEVEL%"
if not "%PIN_RC%"=="0" set "EXITCODE=1"
if exist "%OUT%" type "%OUT%" >> "%LOG%" 2>&1
for %%V in (%ICUE_OTHER_MAJORS%) do %WINGET% pin add --id %ICUE_FAMILY%.%%V %PIN_ARGS% >nul 2>&1
if not "%PIN_RC%"=="0" goto :PinFailed
echo.
echo. >> "%LOG%"
echo ^> (2/2) %WINGET% upgrade %UPGRADE_ARGS%
>>"%LOG%" echo ^> (2/2) %WINGET% upgrade %UPGRADE_ARGS%
echo %MSG_CHECK%
>>"%LOG%" echo %MSG_CHECK%
del "%OUT%" >nul 2>&1
"%PSEXE%" -NoProfile -File "%~dp0%STREAMHELPER%" -FilePath "%WINGET%" -Arguments "upgrade %UPGRADE_ARGS%" -OutputPath "%OUT%"
set "S2_RC=%ERRORLEVEL%"
if not "%S2_RC%"=="0" set "EXITCODE=1"
if exist "%OUT%" type "%OUT%" >> "%LOG%" 2>&1
set "WUG_RESULT=No updates applied"
if not "%S2_RC%"=="0" set "WUG_RESULT=winget upgrade did not complete"
if exist "%OUT%" (
    findstr /i /c:"No installed package found" /c:"No available upgrade" /c:"No applicable update" /c:"No new version available" "%OUT%" >nul 2>&1
    if not errorlevel 1 set "WUG_RESULT=No updates available"
)
if "%S2_RC%"=="0" if exist "%OUT%" (
    findstr /i /c:"Successfully installed" "%OUT%" >nul 2>&1
    if not errorlevel 1 set "WUG_RESULT=Updates applied"
)
if "%WUG_RESULT%"=="No updates applied" set "EXITCODE=1"
if "%WUG_RESULT%"=="No updates available" if "%S1_RC%"=="0" set "EXITCODE=0"
goto :ShowResult
:PinFailed
set "WUG_RESULT=iCUE pin did not complete; winget upgrade skipped"
:ShowResult
set "WUG_DISPLAY=%WUG_RESULT%"
if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="Updates applied" set "WUG_DISPLAY=%MSG_RESULT_UPDATED%"
if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="winget upgrade did not complete" set "WUG_DISPLAY=%MSG_RESULT_INCOMPLETE%"
if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="No updates available" set "WUG_DISPLAY=%MSG_RESULT_NONE%"
if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="No updates applied" set "WUG_DISPLAY=%MSG_RESULT_NOAPPLY%"
if /i "%PROJLANG%"=="TR" if "%WUG_RESULT%"=="iCUE pin did not complete; winget upgrade skipped" set "WUG_DISPLAY=%MSG_PIN_FAILED%"
echo %WUG_DISPLAY%
>>"%LOG%" echo %WUG_DISPLAY%
:Finish
echo.
echo. >> "%LOG%"
if exist "%OUT%" del "%OUT%" >nul 2>&1
echo %MSG_STEP1_EXIT% %S1_RC%
>>"%LOG%" echo %MSG_STEP1_EXIT% %S1_RC%
echo %MSG_STEP2_EXIT% %S2_RC%
>>"%LOG%" echo %MSG_STEP2_EXIT% %S2_RC%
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
