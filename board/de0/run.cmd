@echo off
setlocal
if not defined QUARTUS_BIN set "QUARTUS_BIN=C:\Tools\altera\13.1\quartus\bin"
set "PROJECT=top"
set "REVISION=top"

rem -----------------------------------------
rem Navigate timestamp script
rem -----------------------------------------
cd ..
cd ..
cd rtl_common
cd script
python generate_timestamp_pkg.py
cd ..
cd ..
cd board
cd build
cd de0

rem -----------------------------------------
rem Navigate to Quartus project
rem -----------------------------------------

cd prj
if errorlevel 1 exit /b 1

rem Uses existing src/top_integration_pkg.vhd and src/timestamp_pkg.vhd.
rem Complete SPI pin locations and external I/O timing before hardware use.
pushd "%~dp0prj"
if errorlevel 1 exit /b 1

"%QUARTUS_BIN%\quartus_map.exe" --read_settings_files=on --write_settings_files=off %PROJECT% -c %REVISION%
if errorlevel 1 goto failed
"%QUARTUS_BIN%\quartus_fit.exe" --read_settings_files=on --write_settings_files=off %PROJECT% -c %REVISION%
if errorlevel 1 goto failed
"%QUARTUS_BIN%\quartus_asm.exe" --read_settings_files=on --write_settings_files=off %PROJECT% -c %REVISION%
if errorlevel 1 goto failed
"%QUARTUS_BIN%\quartus_sta.exe" %PROJECT% -c %REVISION%
if errorlevel 1 goto failed

popd
echo Compilation completed successfully.
endlocal
exit /b 0

:failed
set "BUILD_EXIT_CODE=%ERRORLEVEL%"
popd
endlocal & exit /b %BUILD_EXIT_CODE%
