@echo off
setlocal
pushd "%~dp0"
node tools\open-dashboard.mjs
if errorlevel 1 pause
popd
