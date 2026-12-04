@echo off
setlocal
cd /d "%~dp0"
if "%DEEPCLOUD_SERVER_URL%"=="" set "DEEPCLOUD_SERVER_URL=http://192.144.145.23:8080"
call "%~dp0run_mobile.bat" %*
