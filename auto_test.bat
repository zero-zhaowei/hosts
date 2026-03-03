@echo off
chcp 65001 >nul 2>&1
setlocal enabledelayedexpansion

:: ================================================================
::  自动化测试脚本
::  流程: 安装系统 -> Telnet板端 -> 挂载NFS -> 运行测试 -> MD5对比
::        MD5一致则循环继续，不一致则停止
:: ================================================================

:: ── 可配置参数 ──
set "PKG_INSTALLER=.\PackageInstaller.exe"
set "PKG_ARGS=-id 162731 -ip 192.168.52.103 -t 4 -r 0 -os 1"
set "TELNET_IP=192.168.52.220"
set "WAIT_BOOT_SEC=60"
set "WAIT_TELNET_RETRY_SEC=10"
set "MAX_TELNET_RETRIES=30"
set "PS_SCRIPT=%~dp0telnet_exec.ps1"
set "LOG_FILE=%~dp0auto_test.log"

set ITERATION=0

echo ================================================================ >> "!LOG_FILE!"
echo  测试开始于 %date% %time% >> "!LOG_FILE!"
echo ================================================================ >> "!LOG_FILE!"

:LOOP
set /a ITERATION+=1
echo.
echo ================================================================
echo  [%date% %time%] 第 !ITERATION! 次迭代
echo ================================================================
echo [%date% %time%] 第 !ITERATION! 次迭代 >> "!LOG_FILE!"

:: ── Step 1: 执行系统安装 ──
echo [1/4] 执行系统安装...
echo [1/4] 执行系统安装 >> "!LOG_FILE!"
%PKG_INSTALLER% %PKG_ARGS%
if !errorlevel! neq 0 (
    echo [错误] PackageInstaller 失败，错误码: !errorlevel!
    echo [错误] PackageInstaller 失败，错误码: !errorlevel! >> "!LOG_FILE!"
    goto :FAIL
)
echo [1/4] 系统安装完成

:: ── Step 2: 等待板端启动 ──
echo [2/4] 等待板端启动（%WAIT_BOOT_SEC% 秒）...
timeout /t %WAIT_BOOT_SEC% /nobreak >nul

:: ── Step 3: 等待 Telnet 就绪 ──
echo [3/4] 检测 Telnet 服务...
set TELNET_READY=0
for /l %%i in (1,1,%MAX_TELNET_RETRIES%) do (
    if !TELNET_READY! equ 0 (
        powershell -Command "try { $c = New-Object System.Net.Sockets.TcpClient('%TELNET_IP%', 23); $c.Close(); exit 0 } catch { exit 1 }" >nul 2>&1
        if !errorlevel! equ 0 (
            set TELNET_READY=1
            echo [3/4] Telnet 服务已就绪
        ) else (
            echo [3/4] Telnet 未就绪，第 %%i 次重试（%WAIT_TELNET_RETRY_SEC%s 后）...
            timeout /t %WAIT_TELNET_RETRY_SEC% /nobreak >nul
        )
    )
)
if !TELNET_READY! equ 0 (
    echo [错误] Telnet 服务始终不可用，跳过本次迭代
    echo [错误] Telnet 不可用 >> "!LOG_FILE!"
    goto :FAIL
)

:: ── Step 4: Telnet 连接并执行测试 + MD5 对比 ──
echo [4/4] 连接板端执行测试...
powershell -ExecutionPolicy Bypass -File "!PS_SCRIPT!" -TelnetIP "%TELNET_IP%"
set RESULT=!errorlevel!

if !RESULT! equ 0 (
    echo.
    echo [结果] MD5 一致 - 继续下一轮
    echo [第 !ITERATION! 次] MD5 一致 >> "!LOG_FILE!"
    goto :LOOP
)

if !RESULT! equ 1 (
    echo.
    echo ================================================================
    echo  [结果] MD5 不一致！停止测试。
    echo  发现于: 第 !ITERATION! 次迭代
    echo ================================================================
    echo [第 !ITERATION! 次] MD5 不一致 - 停止 >> "!LOG_FILE!"
    goto :END
)

echo [错误] 远程执行异常，错误码: !RESULT!
echo [第 !ITERATION! 次] 远程执行异常，错误码: !RESULT! >> "!LOG_FILE!"
goto :FAIL

:FAIL
echo.
echo ================================================================
echo  [失败] 测试流程异常终止于第 !ITERATION! 次迭代
echo ================================================================
echo [失败] 异常终止于第 !ITERATION! 次 >> "!LOG_FILE!"

:END
echo.
echo 共执行 !ITERATION! 次迭代
echo 日志文件: !LOG_FILE!
echo 测试结束于 %date% %time% >> "!LOG_FILE!"
echo ================================================================ >> "!LOG_FILE!"
pause
