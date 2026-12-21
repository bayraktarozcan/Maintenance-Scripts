@echo off
chcp 65001 >nul 2>&1
setlocal EnableExtensions
set "SCRIPTNAME=Repair-Windows"
set "LOGROOT=Logs"
set "INDEXNAME=index.txt"
set "TSFORMAT=yyyyMMdd_HHmmss"
set "TEXTSCRIPT=..\Tools\Get-ProjectText.ps1"
set "LOGRETENTION=..\Tools\Invoke-LogRetention.ps1"
set "DISM_CMD=DISM"
set "SFC_CMD=sfc"
set "NET_CMD=net"
set "SVC_WUA=wuauserv"
set "SVC_BITS=bits"
set "TIMER_TZ=Europe/Istanbul"
set "TIMER_UTC_OFFSET_HOURS=3"
set "HUMAN_FORMAT=yyyy-MM-dd HH:mm:ss.fff"
set "OUT_PREFIX=rw_sc_"
set "TIMER_PREFIX=rw_"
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
call :SetMessages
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
echo %MSG_INDEX% %INDEX%
>>"%LOG%" echo %MSG_INDEX% %INDEX%
echo %MSG_LANGHINT%
>>"%LOG%" echo %MSG_LANGHINT%
set "OUT=%TEMP%\%OUT_PREFIX%%RANDOM%_%RANDOM%.tmp"
set /a FAILCOUNT=0
set /a REVIEWCOUNT=0
set /a MISSINGCOUNT=0
set /a REBOOTCOUNT=0
set "EXITCODE=0"

echo.
echo %MSG_MODE_HEADER%
>>"%LOG%" echo.
>>"%LOG%" echo %MSG_MODE_HEADER%
echo %MSG_MODE1%
>>"%LOG%" echo %MSG_MODE1%
echo %MSG_MODE2%
>>"%LOG%" echo %MSG_MODE2%
echo.
>>"%LOG%" echo.
call :AskCleanupMode
echo %MSG_SELECTED% %CLEANUP_DESC%
>>"%LOG%" echo %MSG_SELECTED% %CLEANUP_DESC%
if "%CLEANUP_MODE%"=="resetbase" (
    echo %MSG_WARNING%
    >>"%LOG%" echo %MSG_WARNING%
)
call :StartTimer TOTAL_START

echo.
echo. >> "%LOG%"
call :StartTimer S1_START
echo ^> [%START_HUMAN%] (1/9) %DISM_CMD% /Online /Cleanup-Image /CheckHealth
>>"%LOG%" echo ^> [%START_HUMAN%] (1/9) %DISM_CMD% /Online /Cleanup-Image /CheckHealth
%DISM_CMD% /Online /Cleanup-Image /CheckHealth > "%OUT%" 2>&1
set "S1_RC=%ERRORLEVEL%"
call :StopTimer "%S1_START%" S1_MS "%TIME%"
del "%S1_START%" >nul 2>&1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo ^< [%END_HUMAN%] (1/9) rc=%S1_RC% %MSG_ELAPSED%=%S1_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (1/9) rc=%S1_RC% %MSG_ELAPSED%=%S1_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S2_START
echo ^> [%START_HUMAN%] (2/9) %DISM_CMD% /Online /Cleanup-Image /ScanHealth
>>"%LOG%" echo ^> [%START_HUMAN%] (2/9) %DISM_CMD% /Online /Cleanup-Image /ScanHealth
%DISM_CMD% /Online /Cleanup-Image /ScanHealth > "%OUT%" 2>&1
set "S2_RC=%ERRORLEVEL%"
call :StopTimer "%S2_START%" S2_MS "%TIME%"
del "%S2_START%" >nul 2>&1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo ^< [%END_HUMAN%] (2/9) rc=%S2_RC% %MSG_ELAPSED%=%S2_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (2/9) rc=%S2_RC% %MSG_ELAPSED%=%S2_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S3_START
echo ^> [%START_HUMAN%] (3/9) %NET_CMD% start %SVC_WUA%
>>"%LOG%" echo ^> [%START_HUMAN%] (3/9) %NET_CMD% start %SVC_WUA%
%NET_CMD% start %SVC_WUA% > "%OUT%" 2>&1
set "S3_RC=%ERRORLEVEL%"
call :StopTimer "%S3_START%" S3_MS "%TIME%"
del "%S3_START%" >nul 2>&1
call :NetState %SVC_WUA%
set "S3_STATE=%SVC_STATE%"
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo   %MSG_SERVICE_STATE% %SVC_DISPLAY%
>>"%LOG%" echo   %MSG_SERVICE_STATE% %SVC_DISPLAY%
echo ^< [%END_HUMAN%] (3/9) rc=%S3_RC% %MSG_ELAPSED%=%S3_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (3/9) rc=%S3_RC% %MSG_ELAPSED%=%S3_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S4_START
echo ^> [%START_HUMAN%] (4/9) %NET_CMD% start %SVC_BITS%
>>"%LOG%" echo ^> [%START_HUMAN%] (4/9) %NET_CMD% start %SVC_BITS%
%NET_CMD% start %SVC_BITS% > "%OUT%" 2>&1
set "S4_RC=%ERRORLEVEL%"
call :StopTimer "%S4_START%" S4_MS "%TIME%"
del "%S4_START%" >nul 2>&1
call :NetState %SVC_BITS%
set "S4_STATE=%SVC_STATE%"
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo   %MSG_SERVICE_STATE% %SVC_DISPLAY%
>>"%LOG%" echo   %MSG_SERVICE_STATE% %SVC_DISPLAY%
echo ^< [%END_HUMAN%] (4/9) rc=%S4_RC% %MSG_ELAPSED%=%S4_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (4/9) rc=%S4_RC% %MSG_ELAPSED%=%S4_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S5_START
echo ^> [%START_HUMAN%] (5/9) %DISM_CMD% /Online /Cleanup-Image /RestoreHealth
>>"%LOG%" echo ^> [%START_HUMAN%] (5/9) %DISM_CMD% /Online /Cleanup-Image /RestoreHealth
%DISM_CMD% /Online /Cleanup-Image /RestoreHealth > "%OUT%" 2>&1
set "S5_RC=%ERRORLEVEL%"
call :StopTimer "%S5_START%" S5_MS "%TIME%"
del "%S5_START%" >nul 2>&1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo ^< [%END_HUMAN%] (5/9) rc=%S5_RC% %MSG_ELAPSED%=%S5_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (5/9) rc=%S5_RC% %MSG_ELAPSED%=%S5_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S6_START
echo ^> [%START_HUMAN%] (6/9) %DISM_CMD% /Online /Cleanup-Image /AnalyzeComponentStore
>>"%LOG%" echo ^> [%START_HUMAN%] (6/9) %DISM_CMD% /Online /Cleanup-Image /AnalyzeComponentStore
%DISM_CMD% /Online /Cleanup-Image /AnalyzeComponentStore > "%OUT%" 2>&1
set "S6_RC=%ERRORLEVEL%"
call :StopTimer "%S6_START%" S6_MS "%TIME%"
del "%S6_START%" >nul 2>&1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
call :CheckCleanup
set "S6_CLEANUP=%CLEANUP_STATE%"
echo   %MSG_CLEANUP_RECOMMENDED% %CLEANUP_DISPLAY%
>>"%LOG%" echo   %MSG_CLEANUP_RECOMMENDED% %CLEANUP_DISPLAY%
echo ^< [%END_HUMAN%] (6/9) rc=%S6_RC% %MSG_ELAPSED%=%S6_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (6/9) rc=%S6_RC% %MSG_ELAPSED%=%S6_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S7_START
echo ^> [%START_HUMAN%] (7/9) %DISM_CMD% /Online /Cleanup-Image /StartComponentCleanup%CLEANUP_SUFFIX%
>>"%LOG%" echo ^> [%START_HUMAN%] (7/9) %DISM_CMD% /Online /Cleanup-Image /StartComponentCleanup%CLEANUP_SUFFIX%
%DISM_CMD% /Online /Cleanup-Image /StartComponentCleanup%CLEANUP_SUFFIX% > "%OUT%" 2>&1
set "S7_RC=%ERRORLEVEL%"
call :StopTimer "%S7_START%" S7_MS "%TIME%"
del "%S7_START%" >nul 2>&1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
echo ^< [%END_HUMAN%] (7/9) rc=%S7_RC% %MSG_ELAPSED%=%S7_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (7/9) rc=%S7_RC% %MSG_ELAPSED%=%S7_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S8_START
echo ^> [%START_HUMAN%] (8/9) %SFC_CMD% /scannow
>>"%LOG%" echo ^> [%START_HUMAN%] (8/9) %SFC_CMD% /scannow
%SFC_CMD% /scannow > "%OUT%" 2>&1
set "S8_RC=%ERRORLEVEL%"
call :StopTimer "%S8_START%" S8_MS "%TIME%"
del "%S8_START%" >nul 2>&1
type "%OUT%"
call :AppendOut
echo ^< [%END_HUMAN%] (8/9) rc=%S8_RC% %MSG_ELAPSED%=%S8_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (8/9) rc=%S8_RC% %MSG_ELAPSED%=%S8_MS% ms
echo.
echo. >> "%LOG%"

echo.
echo. >> "%LOG%"
call :StartTimer S9_START
echo ^> [%START_HUMAN%] (9/9) %DISM_CMD% /Online /Cleanup-Image /AnalyzeComponentStore
>>"%LOG%" echo ^> [%START_HUMAN%] (9/9) %DISM_CMD% /Online /Cleanup-Image /AnalyzeComponentStore
%DISM_CMD% /Online /Cleanup-Image /AnalyzeComponentStore > "%OUT%" 2>&1
set "S9_RC=%ERRORLEVEL%"
call :StopTimer "%S9_START%" S9_MS "%TIME%"
del "%S9_START%" >nul 2>&1
type "%OUT%"
type "%OUT%" >> "%LOG%" 2>&1
call :CheckCleanup
set "S9_CLEANUP=%CLEANUP_STATE%"
echo   %MSG_CLEANUP_RECOMMENDED% %CLEANUP_DISPLAY%
>>"%LOG%" echo   %MSG_CLEANUP_RECOMMENDED% %CLEANUP_DISPLAY%
echo ^< [%END_HUMAN%] (9/9) rc=%S9_RC% %MSG_ELAPSED%=%S9_MS% ms
>>"%LOG%" echo ^< [%END_HUMAN%] (9/9) rc=%S9_RC% %MSG_ELAPSED%=%S9_MS% ms
echo.
echo. >> "%LOG%"
call :StopTimer "%TOTAL_START%" TOTAL_MS "%TIME%"
del "%TOTAL_START%" >nul 2>&1

echo.
echo. >> "%LOG%"
echo ===== %MSG_SUMMARY% =====
>>"%LOG%" echo ===== %MSG_SUMMARY% =====
call :SummaryLine 1 "DISM /CheckHealth" "%S1_MS%" "%S1_RC%" DISM
call :SummaryLine 2 "DISM /ScanHealth" "%S2_MS%" "%S2_RC%" DISM
call :SummaryLine 3 "%NET_CMD% start %SVC_WUA%" "%S3_MS%" "%S3_RC%" NET "%S3_STATE%"
call :SummaryLine 4 "%NET_CMD% start %SVC_BITS%" "%S4_MS%" "%S4_RC%" NET "%S4_STATE%"
call :SummaryLine 5 "DISM /RestoreHealth" "%S5_MS%" "%S5_RC%" DISM
call :SummaryLine 6 "DISM /AnalyzeComponentStore" "%S6_MS%" "%S6_RC%" DISM "%S6_CLEANUP%"
call :SummaryLine 7 "DISM /StartComponentCleanup%CLEANUP_SUFFIX%" "%S7_MS%" "%S7_RC%" DISM
call :SummaryLine 8 "%SFC_CMD% /scannow" "%S8_MS%" "%S8_RC%" SFC
call :SummaryLine 9 "DISM /AnalyzeComponentStore" "%S9_MS%" "%S9_RC%" DISM "%S9_CLEANUP%"
if not defined TOTAL_MS set "TOTAL_MS=NA"
if "%TOTAL_MS%"=="NA" set /a MISSINGCOUNT+=1
set "OVERALL=SUCCESS"
if %MISSINGCOUNT% GTR 0 set "OVERALL=INDETERMINATE"
if %REVIEWCOUNT% GTR 0 set "OVERALL=REVIEW REQUIRED"
if %FAILCOUNT% GTR 0 set "OVERALL=FAILED"
if %REBOOTCOUNT% GTR 0 if %FAILCOUNT%==0 if %REVIEWCOUNT%==0 if %MISSINGCOUNT%==0 set "OVERALL=SUCCESS (restart required)"
set "OVERALL_DISPLAY=%OVERALL%"
if /i "%PROJLANG%"=="TR" if "%OVERALL%"=="SUCCESS" set "OVERALL_DISPLAY=%MSG_OVERALL_SUCCESS%"
if /i "%PROJLANG%"=="TR" if "%OVERALL%"=="INDETERMINATE" set "OVERALL_DISPLAY=%MSG_OVERALL_INDETERMINATE%"
if /i "%PROJLANG%"=="TR" if "%OVERALL%"=="REVIEW REQUIRED" set "OVERALL_DISPLAY=%MSG_OVERALL_REVIEW%"
if /i "%PROJLANG%"=="TR" if "%OVERALL%"=="FAILED" set "OVERALL_DISPLAY=%MSG_OVERALL_FAILED%"
if /i "%PROJLANG%"=="TR" if "%OVERALL%"=="SUCCESS (restart required)" set "OVERALL_DISPLAY=%MSG_OVERALL_RESTART%"
call :FormatMs "%TOTAL_MS%"
echo %MSG_TOTAL% - %DUR% - %OVERALL_DISPLAY%
>>"%LOG%" echo %MSG_TOTAL% - %DUR% - %OVERALL_DISPLAY%
if not "%OVERALL%"=="SUCCESS" if not "%OVERALL%"=="SUCCESS (restart required)" set "EXITCODE=1"
echo %MSG_EXITCODE% %EXITCODE%
>>"%LOG%" echo %MSG_EXITCODE% %EXITCODE%
echo.
echo. >> "%LOG%"

del "%OUT%" >nul 2>&1
echo.
echo %MSG_LOG% %LOG%
>>"%LOG%" echo %MSG_LOG% %LOG%
echo.
>>"%LOG%" echo.
goto :End

:StartTimer
set "STARTFILE=%TEMP%\%TIMER_PREFIX%start_%RANDOM%_%RANDOM%.tmp"
set "HUMANFILE=%TEMP%\%TIMER_PREFIX%human_%RANDOM%_%RANDOM%.tmp"
set "RW_START=%STARTFILE%"
set "RW_HUMAN=%HUMANFILE%"
del "%STARTFILE%" >nul 2>&1
del "%HUMANFILE%" >nul 2>&1
"%PSEXE%" -NoProfile -Command "$tz=[TimeZoneInfo]::CreateCustomTimeZone($env:TIMER_TZ,[TimeSpan]::FromHours([int]$env:TIMER_UTC_OFFSET_HOURS),$env:TIMER_TZ,$env:TIMER_TZ); $n=[DateTime]::UtcNow; $local=[TimeZoneInfo]::ConvertTimeFromUtc($n,$tz); [IO.File]::WriteAllText($env:RW_HUMAN,$local.ToString($env:HUMAN_FORMAT)); [IO.File]::WriteAllText($env:RW_START,[string]$n.Ticks)" >nul 2>&1
set "START_HUMAN="
set /p START_HUMAN=<"%HUMANFILE%" 2>nul
del "%HUMANFILE%" >nul 2>&1
if not defined START_HUMAN set "START_HUMAN=%MSG_UNKNOWN%"
set "%~1=%STARTFILE%"
exit /b 0

:StopTimer
set "RW_START=%~1"
set "RW_END_CLOCK=%~3"
set "HUMANFILE=%TEMP%\%TIMER_PREFIX%human_%RANDOM%_%RANDOM%.tmp"
set "ELAPSEDFILE=%TEMP%\%TIMER_PREFIX%elapsed_%RANDOM%_%RANDOM%.tmp"
set "RW_HUMAN=%HUMANFILE%"
set "RW_ELAPSED=%ELAPSEDFILE%"
del "%HUMANFILE%" >nul 2>&1
del "%ELAPSEDFILE%" >nul 2>&1
"%PSEXE%" -NoProfile -Command "try { $tz=[TimeZoneInfo]::CreateCustomTimeZone($env:TIMER_TZ,[TimeSpan]::FromHours([int]$env:TIMER_UTC_OFFSET_HOURS),$env:TIMER_TZ,$env:TIMER_TZ); $startTicks=[long]([IO.File]::ReadAllText($env:RW_START)); $startUtc=[DateTime]::new($startTicks,[DateTimeKind]::Utc); $startLocal=[TimeZoneInfo]::ConvertTimeFromUtc($startUtc,$tz); try { $endTime=[TimeSpan]::Parse($env:RW_END_CLOCK,[Globalization.CultureInfo]::CurrentCulture) } catch { $endTime=[DateTime]::Parse($env:RW_END_CLOCK,[Globalization.CultureInfo]::CurrentCulture).TimeOfDay }; $endLocal=$startLocal.Date.Add($endTime); if ($endLocal -lt $startLocal) { $endLocal=$endLocal.AddDays(1) }; $ms=[int64](($endLocal-$startLocal).TotalMilliseconds); [IO.File]::WriteAllText($env:RW_HUMAN,$endLocal.ToString($env:HUMAN_FORMAT)); [IO.File]::WriteAllText($env:RW_ELAPSED,[string]$ms) } catch { [IO.File]::WriteAllText($env:RW_HUMAN,$env:MSG_UNKNOWN); [IO.File]::WriteAllText($env:RW_ELAPSED,'NA') }" >nul 2>&1
set "END_HUMAN="
set /p END_HUMAN=<"%HUMANFILE%" 2>nul
set "MS="
set /p MS=<"%ELAPSEDFILE%" 2>nul
del "%HUMANFILE%" >nul 2>&1
del "%ELAPSEDFILE%" >nul 2>&1
if not defined END_HUMAN set "END_HUMAN=%MSG_UNKNOWN%"
if not defined MS set "MS=NA"
set "%~2=%MS%"
exit /b 0

:FormatMs
set "DUR=NA ms"
if "%~1"=="" exit /b 0
if "%~1"=="NA" exit /b 0
set "DUR=%~1 ms"
set /a DUR_SEC=%~1/1000
set /a DUR_REM=%~1-DUR_SEC*1000
set /a DUR_REM=1000+DUR_REM
set "DUR_REM=%DUR_REM:~1%"
set "DUR=%DUR_SEC%.%DUR_REM% s"
exit /b 0

:AppendOut
if not exist "%OUT%" exit /b 0
"%PSEXE%" -NoProfile -Command "try { $reader=[IO.StreamReader]::new($env:OUT,$true); try { $text=$reader.ReadToEnd() } finally { $reader.Dispose() }; [IO.File]::AppendAllText($env:LOG,$text,(New-Object System.Text.UTF8Encoding($false))) } catch { exit 1 }" >nul 2>&1
if errorlevel 1 echo %MSG_WARN_APPEND%
if errorlevel 1 >>"%LOG%" echo %MSG_WARN_APPEND%
exit /b 0

:CheckCleanup
set "CLEANUP_STATE=UNKNOWN"
findstr /i /c:"Cleanup Recommended" "%OUT%" 2>nul | findstr /i /c:": Yes" >nul 2>&1
if not errorlevel 1 set "CLEANUP_STATE=YES"
if "%CLEANUP_STATE%"=="UNKNOWN" findstr /i /c:"Cleanup Recommended" "%OUT%" 2>nul | findstr /i /c:": No" >nul 2>&1
if "%CLEANUP_STATE%"=="UNKNOWN" if not errorlevel 1 set "CLEANUP_STATE=NO"
set "CLEANUP_DISPLAY=%CLEANUP_STATE%"
if /i "%PROJLANG%"=="TR" if "%CLEANUP_STATE%"=="YES" set "CLEANUP_DISPLAY=%MSG_STATE_YES%"
if /i "%PROJLANG%"=="TR" if "%CLEANUP_STATE%"=="NO" set "CLEANUP_DISPLAY=%MSG_STATE_NO%"
if /i "%PROJLANG%"=="TR" if "%CLEANUP_STATE%"=="UNKNOWN" set "CLEANUP_DISPLAY=%MSG_STATE_UNKNOWN%"
exit /b 0

:NetState
set "SVC_STATE=UNKNOWN"
sc query "%~1" >nul 2>&1
set "SVC_RC=%ERRORLEVEL%"
if "%SVC_RC%"=="1060" set "SVC_STATE=MISSING"
if not "%SVC_RC%"=="0" if not "%SVC_RC%"=="1060" set "SVC_STATE=UNKNOWN"
call :SetSvcDisplay
if not "%SVC_RC%"=="0" exit /b 0
for /f "tokens=3" %%A in ('sc query "%~1" 2^>nul ^| findstr /r /c:"STATE"') do set "SVC_STATE=%%A"
call :SetSvcDisplay
exit /b 0

:SetSvcDisplay
set "SVC_DISPLAY=%SVC_STATE%"
if /i "%PROJLANG%"=="TR" if "%SVC_STATE%"=="MISSING" set "SVC_DISPLAY=%MSG_SVC_MISSING%"
if /i "%PROJLANG%"=="TR" if "%SVC_STATE%"=="UNKNOWN" set "SVC_DISPLAY=%MSG_SVC_UNKNOWN%"
exit /b 0

:SummaryLine
set "N=%~1"
set "NAME=%~2"
set "MS=%~3"
set "RC=%~4"
set "KIND=%~5"
set "DETAIL=%~6"
set "RESULT=REVIEW"
set "NOTE="
if not defined MS set "RESULT=MISSING"
if not defined RC set "RESULT=MISSING"
if "%RESULT%"=="MISSING" goto :SumEmit
if "%MS%"=="NA" set "RESULT=MISSING"
if "%RC%"=="NA" set "RESULT=MISSING"
if "%RESULT%"=="MISSING" goto :SumEmit
goto :SumClassify

:SumClassify
if /i "%KIND%"=="DISM" goto :SumDISM
if /i "%KIND%"=="NET" goto :SumNET
if /i "%KIND%"=="SFC" goto :SumSFC
goto :SumEmit

:SumDISM
if "%RC%"=="0" set "RESULT=OK"
if "%RC%"=="3010" set "RESULT=REBOOT"
if "%RC%"=="3010" set "NOTE=(restart required)"
if not "%RC%"=="0" if not "%RC%"=="3010" set "RESULT=FAIL"
if /i "%DETAIL%"=="YES" if "%RESULT%"=="REBOOT" set "NOTE=(cleanup recommended; restart required)"
if /i "%DETAIL%"=="YES" if not "%RESULT%"=="FAIL" if not "%RESULT%"=="REBOOT" set "NOTE=(cleanup recommended)"
if /i "%DETAIL%"=="YES" if not "%RESULT%"=="FAIL" set "RESULT=REVIEW"
if /i "%DETAIL%"=="UNKNOWN" if "%RESULT%"=="REBOOT" set "NOTE=(verify cleanup recommendation; restart required)"
if /i "%DETAIL%"=="UNKNOWN" if not "%RESULT%"=="FAIL" if not "%RESULT%"=="REBOOT" set "NOTE=(verify cleanup recommendation)"
if /i "%DETAIL%"=="UNKNOWN" if not "%RESULT%"=="FAIL" set "RESULT=REVIEW"
goto :SumEmit

:SumNET
if "%DETAIL%"=="MISSING" goto :SumNETMissing
if "%RC%"=="0" if "%DETAIL%"=="4" set "RESULT=OK"
if "%RC%"=="2" if "%DETAIL%"=="4" set "RESULT=OK"
if "%RC%"=="2" if "%DETAIL%"=="4" set "NOTE=(already running)"
if "%RC%"=="0" if not "%DETAIL%"=="4" set "RESULT=REVIEW"
if "%RC%"=="0" if not "%DETAIL%"=="4" set "NOTE=(verify service state)"
if "%RC%"=="2" if not "%DETAIL%"=="4" set "RESULT=REVIEW"
if "%RC%"=="2" if not "%DETAIL%"=="4" set "NOTE=(verify service state)"
if not "%RC%"=="0" if not "%RC%"=="2" set "RESULT=FAIL"
goto :SumEmit

:SumNETMissing
set "RESULT=FAIL"
set "NOTE=(service missing)"
goto :SumEmit

:SumSFC
if "%RC%"=="0" set "RESULT=OK"
if "%RC%"=="1" set "RESULT=REVIEW"
if "%RC%"=="1" set "NOTE=(SFC reported a condition; check CBS.log)"
if "%RC%"=="2" set "RESULT=FAIL"
if "%RC%"=="3" set "RESULT=FAIL"
if not "%RC%"=="0" if not "%RC%"=="1" if not "%RC%"=="2" if not "%RC%"=="3" set "RESULT=REVIEW"
goto :SumEmit

:SumEmit
if "%RESULT%"=="REBOOT" set /a REBOOTCOUNT+=1
if "%RESULT%"=="FAIL" set /a FAILCOUNT+=1
if "%RESULT%"=="REVIEW" set /a REVIEWCOUNT+=1
if "%RESULT%"=="MISSING" set /a MISSINGCOUNT+=1
set "RESULT_DISPLAY=%RESULT%"
if /i "%PROJLANG%"=="TR" if "%RESULT%"=="OK" set "RESULT_DISPLAY=%MSG_STATUS_OK%"
if /i "%PROJLANG%"=="TR" if "%RESULT%"=="REBOOT" set "RESULT_DISPLAY=%MSG_STATUS_REBOOT%"
if /i "%PROJLANG%"=="TR" if "%RESULT%"=="FAIL" set "RESULT_DISPLAY=%MSG_STATUS_FAIL%"
if /i "%PROJLANG%"=="TR" if "%RESULT%"=="REVIEW" set "RESULT_DISPLAY=%MSG_STATUS_REVIEW%"
if /i "%PROJLANG%"=="TR" if "%RESULT%"=="MISSING" set "RESULT_DISPLAY=%MSG_STATUS_MISSING%"
set "NOTE_DISPLAY=%NOTE%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(restart required)" set "NOTE_DISPLAY=%MSG_NOTE_RESTART%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(cleanup recommended; restart required)" set "NOTE_DISPLAY=%MSG_NOTE_CLEANUP_RESTART%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(cleanup recommended)" set "NOTE_DISPLAY=%MSG_NOTE_CLEANUP%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(verify cleanup recommendation; restart required)" set "NOTE_DISPLAY=%MSG_NOTE_VERIFY_RESTART%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(verify cleanup recommendation)" set "NOTE_DISPLAY=%MSG_NOTE_VERIFY%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(already running)" set "NOTE_DISPLAY=%MSG_NOTE_RUNNING%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(verify service state)" set "NOTE_DISPLAY=%MSG_NOTE_SERVICE%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(service missing)" set "NOTE_DISPLAY=%MSG_NOTE_MISSING%"
if /i "%PROJLANG%"=="TR" if "%NOTE%"=="(SFC reported a condition; check CBS.log)" set "NOTE_DISPLAY=%MSG_NOTE_SFC%"
call :FormatMs "%MS%"
echo %N%^) %NAME% - %DUR% - rc=%RC% - %RESULT_DISPLAY% %NOTE_DISPLAY%
>>"%LOG%" echo %N%^) %NAME% - %DUR% - rc=%RC% - %RESULT_DISPLAY% %NOTE_DISPLAY%
exit /b 0

:SetMessages
if not defined PROJLANG set "PROJLANG=EN"
rem Visible text: English first; the Turkish line applies when PROJLANG=TR.
set "MSG_INDEX=Index:"
if /i "%PROJLANG%"=="TR" set "MSG_INDEX=Dizin:"
set "MSG_LANGHINT=Language: %PROJLANG%; Change: open %PROJDIR%Config.ini and set Language=EN or TR; Parameters: none"
if /i "%PROJLANG%"=="TR" set "MSG_LANGHINT=Dil: %PROJLANG%; Değiştirme: %PROJDIR%Config.ini dosyasını açıp Language=EN veya TR yazın; Parametreler: yok"
set "MSG_MODE_HEADER=Component store cleanup mode:"
if /i "%PROJLANG%"=="TR" set "MSG_MODE_HEADER=Bileşen deposu temizlik modu:"
set "MSG_MODE1=  [1] Standard - DISM /StartComponentCleanup - keeps update uninstall capability"
if /i "%PROJLANG%"=="TR" set "MSG_MODE1=  [1] Standart - DISM /StartComponentCleanup - güncelleme kaldırma yeteneğini korur"
set "MSG_MODE2=  [2] ResetBase - adds /ResetBase - existing update packages can no longer be uninstalled"
if /i "%PROJLANG%"=="TR" set "MSG_MODE2=  [2] ResetBase - /ResetBase ekler - mevcut güncelleme paketleri artık kaldırılamaz"
set "MSG_SELECTED=Selected mode:"
if /i "%PROJLANG%"=="TR" set "MSG_SELECTED=Seçilen mod:"
set "MSG_WARNING=WARNING: existing update packages can no longer be uninstalled."
if /i "%PROJLANG%"=="TR" set "MSG_WARNING=UYARI: mevcut güncelleme paketleri artık kaldırılamaz."
set "MSG_PROMPT=Select 1 or 2 [1]: "
if /i "%PROJLANG%"=="TR" set "MSG_PROMPT=1 veya 2 seçin [1]: "
set "MSG_INVALID=Invalid selection; using Standard."
if /i "%PROJLANG%"=="TR" set "MSG_INVALID=Geçersiz seçim; Standart kullanılıyor."
set "MSG_ELAPSED=elapsed"
if /i "%PROJLANG%"=="TR" set "MSG_ELAPSED=süre"
set "MSG_SERVICE_STATE=Service state:"
if /i "%PROJLANG%"=="TR" set "MSG_SERVICE_STATE=Hizmet durumu:"
set "MSG_CLEANUP_RECOMMENDED=Cleanup recommended:"
if /i "%PROJLANG%"=="TR" set "MSG_CLEANUP_RECOMMENDED=Temizlik öneriliyor:"
set "MSG_SUMMARY=SUMMARY"
if /i "%PROJLANG%"=="TR" set "MSG_SUMMARY=ÖZET"
set "MSG_TOTAL=TOTAL"
if /i "%PROJLANG%"=="TR" set "MSG_TOTAL=TOPLAM"
set "MSG_EXITCODE=Exit code:"
if /i "%PROJLANG%"=="TR" set "MSG_EXITCODE=Çıkış kodu:"
set "MSG_LOG=Log:"
if /i "%PROJLANG%"=="TR" set "MSG_LOG=Günlük:"
set "MSG_WARN_APPEND=[WARN] Could not append stage output."
if /i "%PROJLANG%"=="TR" set "MSG_WARN_APPEND=[UYARI] Aşama çıktısı eklenemedi."
set "MSG_UNKNOWN=unknown"
if /i "%PROJLANG%"=="TR" set "MSG_UNKNOWN=bilinmiyor"
set "MSG_STATUS_OK=OK"
if /i "%PROJLANG%"=="TR" set "MSG_STATUS_OK=TAMAM"
set "MSG_STATUS_REBOOT=REBOOT"
if /i "%PROJLANG%"=="TR" set "MSG_STATUS_REBOOT=YENİDEN BAŞLATMA"
set "MSG_STATUS_FAIL=FAIL"
if /i "%PROJLANG%"=="TR" set "MSG_STATUS_FAIL=BAŞARISIZ"
set "MSG_STATUS_REVIEW=REVIEW"
if /i "%PROJLANG%"=="TR" set "MSG_STATUS_REVIEW=İNCELEME"
set "MSG_STATUS_MISSING=MISSING"
if /i "%PROJLANG%"=="TR" set "MSG_STATUS_MISSING=EKSİK"
set "MSG_OVERALL_SUCCESS=SUCCESS"
if /i "%PROJLANG%"=="TR" set "MSG_OVERALL_SUCCESS=BAŞARILI"
set "MSG_OVERALL_INDETERMINATE=INDETERMINATE"
if /i "%PROJLANG%"=="TR" set "MSG_OVERALL_INDETERMINATE=BELİRSİZ"
set "MSG_OVERALL_REVIEW=REVIEW REQUIRED"
if /i "%PROJLANG%"=="TR" set "MSG_OVERALL_REVIEW=İNCELEME GEREKLİ"
set "MSG_OVERALL_FAILED=FAILED"
if /i "%PROJLANG%"=="TR" set "MSG_OVERALL_FAILED=BAŞARISIZ"
set "MSG_OVERALL_RESTART=SUCCESS (restart required)"
if /i "%PROJLANG%"=="TR" set "MSG_OVERALL_RESTART=BAŞARILI (yeniden başlatma gerekli)"
set "MSG_SVC_MISSING=MISSING"
if /i "%PROJLANG%"=="TR" set "MSG_SVC_MISSING=EKSİK"
set "MSG_SVC_UNKNOWN=UNKNOWN"
if /i "%PROJLANG%"=="TR" set "MSG_SVC_UNKNOWN=BİLİNMİYOR"
set "MSG_STATE_YES=YES"
if /i "%PROJLANG%"=="TR" set "MSG_STATE_YES=EVET"
set "MSG_STATE_NO=NO"
if /i "%PROJLANG%"=="TR" set "MSG_STATE_NO=HAYIR"
set "MSG_STATE_UNKNOWN=UNKNOWN"
if /i "%PROJLANG%"=="TR" set "MSG_STATE_UNKNOWN=BİLİNMİYOR"
set "MSG_NOTE_RESTART=(restart required)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_RESTART=(yeniden başlatma gerekli)"
set "MSG_NOTE_CLEANUP_RESTART=(cleanup recommended; restart required)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_CLEANUP_RESTART=(temizlik öneriliyor; yeniden başlatma gerekli)"
set "MSG_NOTE_CLEANUP=(cleanup recommended)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_CLEANUP=(temizlik öneriliyor)"
set "MSG_NOTE_VERIFY_RESTART=(verify cleanup recommendation; restart required)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_VERIFY_RESTART=(temizlik önerisini doğrulayın; yeniden başlatma gerekli)"
set "MSG_NOTE_VERIFY=(verify cleanup recommendation)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_VERIFY=(temizlik önerisini doğrulayın)"
set "MSG_NOTE_RUNNING=(already running)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_RUNNING=(zaten çalışıyor)"
set "MSG_NOTE_SERVICE=(verify service state)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_SERVICE=(hizmet durumunu doğrulayın)"
set "MSG_NOTE_MISSING=(service missing)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_MISSING=(hizmet eksik)"
set "MSG_NOTE_SFC=(SFC reported a condition; check CBS.log)"
if /i "%PROJLANG%"=="TR" set "MSG_NOTE_SFC=(SFC bir durum bildirdi; CBS.log dosyasını denetleyin)"
exit /b 0

:AskCleanupMode
set "CLEANUP_CHOICE="
set /p "CLEANUP_CHOICE=%MSG_PROMPT%"
if defined CLEANUP_CHOICE set "CLEANUP_CHOICE=%CLEANUP_CHOICE:"=%"
if not defined CLEANUP_CHOICE goto :ModeStandard
if "%CLEANUP_CHOICE%"=="1" goto :ModeStandard
if "%CLEANUP_CHOICE%"=="2" goto :ModeResetBase
echo %MSG_INVALID%
>>"%LOG%" echo %MSG_INVALID%
goto :ModeStandard

:ModeStandard
set "CLEANUP_MODE=standard"
set "CLEANUP_SUFFIX="
set "CLEANUP_DESC=%DISM_CMD% /Online /Cleanup-Image /StartComponentCleanup"
exit /b 0

:ModeResetBase
set "CLEANUP_MODE=resetbase"
set "CLEANUP_SUFFIX= /ResetBase"
set "CLEANUP_DESC=%DISM_CMD% /Online /Cleanup-Image /StartComponentCleanup /ResetBase"
exit /b 0

:End
"%PSEXE%" -NoProfile -File "%~dp0%LOGRETENTION%" -LogDir "%LOGDIR%" >>"%LOG%" 2>&1
pause
exit /b %EXITCODE%
