@echo off
cd /d "%~dp0"
call "%~dp0scripts\ensure-python.bat"
if %errorlevel% neq 0 exit /b 1
python "%~dp0doctor_lab.py" %*
pause
