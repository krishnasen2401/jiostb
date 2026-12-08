@echo off
cd /d "%~dp0"
call "%~dp0..\scripts\ensure-python.bat"
if %errorlevel% neq 0 exit /b 1

echo Starting HTTP/HTTPS Monitor Proxy on 0.0.0.0:8888 ...
python "%~dp0proxy_server.py" --port 8888
pause
