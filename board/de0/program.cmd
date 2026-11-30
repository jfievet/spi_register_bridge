@echo off
setlocal
if not defined QUARTUS_BIN set "QUARTUS_BIN=C:\Tools\altera\13.1\quartus\bin"
if not defined PROGRAMMER_CABLE set "PROGRAMMER_CABLE=1"
set "SOF_FILE=%~dp0prj\output_files\top.sof"

if not exist "%SOF_FILE%" (
    echo ERROR: Programming file not found: "%SOF_FILE%"
    exit /b 1
)
"%QUARTUS_BIN%\quartus_pgm.exe" -c "%PROGRAMMER_CABLE%" -m JTAG -o "p;%SOF_FILE%"
set "PROGRAM_EXIT_CODE=%ERRORLEVEL%"
endlocal & exit /b %PROGRAM_EXIT_CODE%
