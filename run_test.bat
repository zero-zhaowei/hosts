@echo off
setlocal enabledelayedexpansion

:: ============================================================
::  自动化安装 + MD5 对比循环测试脚本
::  流程:
::    1. 运行 PackageInstaller.exe 完成系统烧录
::    2. 等待板端启动
::    3. Telnet 到 192.168.52.220，挂载 NFS，执行 ./test
::    4. 对比 out.1 与 out.2 的 MD5
::       - 一致 → 重新烧录，进入下一轮
::       - 不一致 → 打印差异信息并退出
:: ============================================================

:: ---------- 可调参数 ----------
set INSTALLER=.\PackageInstaller.exe
set INSTALL_ARGS=-id 162731 -ip 192.168.52.103 -t 4 -r 0 -os 1
set TELNET_HOST=192.168.52.220
set BOOT_WAIT=60
set HELPER_PS1=%~dp0telnet_helper.ps1

:: PowerShell 超时参数（秒）
set CONN_TIMEOUT=90
set TEST_TIMEOUT=120
:: ---------------------------------

set ROUND=0

echo ============================================================
echo   自动化 MD5 循环对比测试
echo   安装目标 : %INSTALL_ARGS%
echo   测试板端 : %TELNET_HOST%
echo ============================================================

:LOOP_START
set /a ROUND+=1
echo.
echo ============================================================
echo   第 !ROUND! 轮开始
echo ============================================================

:: ---------- Step 1: 系统烧录 ----------
echo [Step 1] 执行系统安装: %INSTALLER% %INSTALL_ARGS%
%INSTALLER% %INSTALL_ARGS%
if !ERRORLEVEL! NEQ 0 (
    echo [ERROR] PackageInstaller.exe 返回错误码 !ERRORLEVEL!，终止测试。
    goto :FAIL
)
echo [OK] 安装程序执行完毕。

:: ---------- Step 2: 等待板端启动 ----------
echo [Step 2] 等待设备启动 %BOOT_WAIT% 秒...
timeout /t %BOOT_WAIT% /nobreak >nul
echo [OK] 等待完成。

:: ---------- Step 3: Telnet 执行测试并取 MD5 ----------
echo [Step 3] 连接 %TELNET_HOST%，执行测试并获取 MD5...
set RESULT_FILE=%TEMP%\telnet_result_!ROUND!.txt

powershell.exe -NoProfile -ExecutionPolicy Bypass ^
    -File "%HELPER_PS1%" ^
    -TelnetHost %TELNET_HOST% ^
    -TelnetPort 23 ^
    -ConnTimeout %CONN_TIMEOUT% ^
    -TestTimeout %TEST_TIMEOUT% ^
    > "!RESULT_FILE!" 2>&1

set PS_EXIT=!ERRORLEVEL!

echo --- Telnet 执行日志 (第 !ROUND! 轮) ---
type "!RESULT_FILE!"
echo --- 日志结束 ---

:: ---------- Step 4: 判断结果 ----------
if !PS_EXIT! EQU 0 (
    echo.
    echo [第 !ROUND! 轮] MD5 一致，继续下一轮...
    goto :LOOP_START
)

if !PS_EXIT! EQU 1 (
    echo.
    echo ============================================================
    echo   [STOP] 在第 !ROUND! 轮检测到 MD5 不一致，测试终止！
    echo   请查看上方日志获取具体的 MD5 差异信息。
    echo ============================================================
    goto :FAIL
)

:: PS_EXIT == 2: 连接或执行错误
echo.
echo [ERROR] 第 !ROUND! 轮发生连接/执行错误（退出码 !PS_EXIT!），测试终止。
goto :FAIL

:FAIL
echo.
echo 脚本已退出（共执行 %ROUND% 轮）。
endlocal
exit /b 1
