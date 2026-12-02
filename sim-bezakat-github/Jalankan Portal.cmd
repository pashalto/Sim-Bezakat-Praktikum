@echo off
cd /d "%~dp0"
set "PHP_BIN=php"
where php >nul 2>nul
if errorlevel 1 (
  if exist "C:\xampp\php\php.exe" (
    set "PHP_BIN=C:\xampp\php\php.exe"
  ) else if exist "D:\xampp\php\php.exe" (
    set "PHP_BIN=D:\xampp\php\php.exe"
  ) else (
    echo PHP belum ditemukan. Instal PHP atau tambahkan ke PATH.
    pause
    exit /b 1
  )
)
if not exist "storage\tmp" mkdir "storage\tmp"
echo SIM-BEZAKAT PHP: http://127.0.0.1:8088
echo Biarkan terminal ini terbuka. Tekan Ctrl+C untuk berhenti.
"%PHP_BIN%" -d display_errors=0 -d upload_tmp_dir="%CD%\storage\tmp" -d sys_temp_dir="%CD%\storage\tmp" -S 127.0.0.1:8088 -t public router.php
pause
