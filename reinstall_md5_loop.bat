@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "SCRIPT_DIR=%~dp0"
set "INSTALLER=%SCRIPT_DIR%PackageInstaller.exe"
set "PS_SCRIPT=%SCRIPT_DIR%run_telnet_md5_check.ps1"

set "INSTALL_ARGS=-id 162731 -ip 192.168.52.103 -t 4 -r 0 -os 1"
set "TELNET_IP=192.168.52.220"
set "TELNET_USER=root"
set "MOUNT_COMMAND=mkdir /mnt/nfs;mount -t nfs -o nolock 192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga /mnt/nfs/"
set "TEST_DIR=/mnt/nfs/ip_sdk_265_failed/14400668/"
set "TIMEOUT_SEC=7200"

set "MAX_ROUNDS=0"
if not "%~1"=="" set "MAX_ROUNDS=%~1"

if not exist "%INSTALLER%" (
    echo [ERROR] 未找到安装程序: "%INSTALLER%"
    exit /b 1
)

if not exist "%PS_SCRIPT%" (
    echo [ERROR] 未找到 PowerShell 脚本: "%PS_SCRIPT%"
    exit /b 1
)

if not "!MAX_ROUNDS!"=="0" (
    echo !MAX_ROUNDS!| findstr /R "^[0-9][0-9]*$" >nul
    if errorlevel 1 (
        echo [ERROR] MAX_ROUNDS 参数必须是数字，例如: reinstall_md5_loop.bat 10
        exit /b 1
    )
)

set /a ROUND=0

:LOOP
set /a ROUND+=1
echo.
echo [INFO] ===================================
echo [INFO] 第 !ROUND! 轮开始
echo [INFO] ===================================

echo [INFO] 执行安装命令...
"%INSTALLER%" %INSTALL_ARGS%
set "INSTALL_RET=!ERRORLEVEL!"
if not "!INSTALL_RET!"=="0" (
    echo [ERROR] PackageInstaller 执行失败，错误码: !INSTALL_RET!
    exit /b !INSTALL_RET!
)

set "LOG_FILE=%SCRIPT_DIR%telnet_round_!ROUND!.log"
echo [INFO] 开始 telnet 执行测试并比对 MD5...
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" ^
  -HostIp "%TELNET_IP%" ^
  -Username "%TELNET_USER%" ^
  -MountCommand "%MOUNT_COMMAND%" ^
  -TestDir "%TEST_DIR%" ^
  -TimeoutSec %TIMEOUT_SEC% ^
  -LogPath "%LOG_FILE%"
set "TELNET_RET=!ERRORLEVEL!"

if "!TELNET_RET!"=="0" (
    echo [INFO] 本轮 MD5 一致，继续下一轮...
) else if "!TELNET_RET!"=="10" (
    echo [WARN] 检测到 MD5 不一致，停止循环。
    echo [WARN] 请查看日志: "!LOG_FILE!"
    exit /b 0
) else (
    echo [ERROR] telnet 或解析过程失败，错误码: !TELNET_RET!
    echo [ERROR] 请查看日志: "!LOG_FILE!"
    exit /b !TELNET_RET!
)

if not "!MAX_ROUNDS!"=="0" (
    if !ROUND! GEQ !MAX_ROUNDS! (
        echo [INFO] 已达到最大轮数 !MAX_ROUNDS!，脚本正常结束。
        exit /b 0
    )
)

goto :LOOP
