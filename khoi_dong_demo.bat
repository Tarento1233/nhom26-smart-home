@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo === Khoi dong demo Nha thong minh - Nhom 26 (Ban Final TLS/WSS/HTTPS) ===
echo.

set "VBOX=C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
echo [1/4] Home Assistant (phan mo rong, neu co)...
if not exist "%VBOX%" goto prep
"%VBOX%" showvminfo "HomeAssistant-IoT" >nul 2>&1
if errorlevel 1 goto prep
"%VBOX%" startvm "HomeAssistant-IoT" --type headless >nul 2>&1
echo    Home Assistant: http://localhost:8123

:prep
echo [2/4] Kiem tra CA, TLS va firmware ESP32...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0node_red\prepare-demo.ps1"
if errorlevel 1 (
    echo.
    echo [LOI] Khong chuan bi duoc moi truong demo. Xem thong bao o tren.
    pause
    exit /b 1
)

echo [3/4] Khoi dong Node-RED + MQTT Broker (TLS/WSS/HTTPS)...
call "%~dp0khoi_dong_node_red.bat" -NoBrowser
if errorlevel 1 exit /b 1

start "" "https://localhost:1880/dashboard/room"
start "" "https://localhost:1880/"

echo [4/4] Mo Wokwi trong VS Code...
call "%~dp0mo_wokwi_vscode.bat"

echo.
echo ============================================================================
echo   DA SAN SANG DEMO!
echo   - Dashboard       : https://localhost:1880/dashboard/room
echo   - Node-RED Editor : https://localhost:1880/
echo   - Giong noi Voice : https://localhost:1880/voice/voice.html
echo   - Tai khoan web   : %~dp0node_red\data\TAI_KHOAN_DEMO.txt
echo.
echo   Buoc tiep theo trong VS Code:
echo   1. Bam F1 -^> Wokwi: Start Simulator (firmware TLS da build san).
echo   2. Xep cua so Wokwi va trinh duyet CANH NHAU (khong an tab Wokwi).
echo   3. Cho LCD hien OK va Dashboard bao "Phong da ket noi".
echo   4. Khi dung xong, chay tat_node_red.bat (hoac TAT_DEMO_NHOM26.bat).
echo ============================================================================
pause
