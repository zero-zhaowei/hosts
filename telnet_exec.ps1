# telnet_exec.ps1
# Telnet 到板端执行 NFS 挂载、运行测试、MD5 对比
# 返回值: 0=MD5一致, 1=MD5不一致, 2=解析失败, 3=连接/执行异常

param(
    [string]$TelnetIP     = "192.168.52.220",
    [int]   $TelnetPort   = 23,
    [string]$Username      = "root",
    [string]$NfsSource     = "192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga",
    [string]$NfsMount      = "/mnt/nfs",
    [string]$TestDir       = "/mnt/nfs/ip_sdk_265_failed/14400668",
    [int]   $TestTimeoutSec = 300
)

$ErrorActionPreference = "Stop"
$MARKER_CMD  = "===CMD_DONE==="
$MARKER_MD5  = "===MD5_DONE==="

function Write-Log($msg) {
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Write-Host "[$ts] $msg"
}

function Read-Telnet {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [int]$TimeoutSec = 10,
        [string]$WaitFor  = $null
    )
    $result   = New-Object System.Text.StringBuilder
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $buf      = New-Object byte[] 4096

    while ((Get-Date) -lt $deadline) {
        if ($Stream.DataAvailable) {
            $n = $Stream.Read($buf, 0, $buf.Length)
            $i = 0
            while ($i -lt $n) {
                if ($buf[$i] -eq 255 -and ($i + 2) -lt $n) {
                    $cmd = $buf[$i + 1]
                    $opt = $buf[$i + 2]
                    $resp = New-Object byte[] 3
                    $resp[0] = 255
                    if ($cmd -eq 251 -or $cmd -eq 252) {
                        $resp[1] = 254   # DONT
                    } elseif ($cmd -eq 253 -or $cmd -eq 254) {
                        $resp[1] = 252   # WONT
                    } else {
                        $i += 3; continue
                    }
                    $resp[2] = $opt
                    $Stream.Write($resp, 0, 3)
                    $i += 3
                } else {
                    [void]$result.Append([char]$buf[$i])
                    $i++
                }
            }
            if ($WaitFor -and $result.ToString().Contains($WaitFor)) { break }
            $deadline = (Get-Date).AddSeconds(2)
        } else {
            Start-Sleep -Milliseconds 100
        }
    }
    return $result.ToString()
}

function Send-Text {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [string]$Text
    )
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($Text)
    $Stream.Write($bytes, 0, $bytes.Length)
    $Stream.Flush()
}

function Send-Command {
    param(
        [System.Net.Sockets.NetworkStream]$Stream,
        [string]$Command,
        [string]$Marker,
        [int]$TimeoutSec = 30
    )
    Write-Log "[CMD] $Command"
    Send-Text -Stream $Stream -Text "$Command`r`n"
    Start-Sleep -Milliseconds 200
    Send-Text -Stream $Stream -Text "echo '$Marker'`r`n"
    $output = Read-Telnet -Stream $Stream -TimeoutSec $TimeoutSec -WaitFor $Marker
    return $output
}

# ── 主流程 ──

$client = $null
try {
    Write-Log "连接 $TelnetIP`:$TelnetPort ..."
    $client = New-Object System.Net.Sockets.TcpClient
    $client.ReceiveTimeout = 10000
    $client.SendTimeout    = 5000
    $client.Connect($TelnetIP, $TelnetPort)
    $stream = $client.GetStream()

    # 等待登录提示
    Write-Log "等待登录提示..."
    $resp = Read-Telnet -Stream $stream -TimeoutSec 15 -WaitFor "login"
    Write-Host $resp

    # 发送用户名
    Send-Text -Stream $stream -Text "$Username`r`n"
    Start-Sleep -Seconds 2
    $resp = Read-Telnet -Stream $stream -TimeoutSec 10
    Write-Host $resp

    # 如果出现密码提示则发送空密码
    if ($resp -match "[Pp]assword") {
        Send-Text -Stream $stream -Text "`r`n"
        Start-Sleep -Seconds 2
        $resp = Read-Telnet -Stream $stream -TimeoutSec 10
        Write-Host $resp
    }

    # 等待 shell 提示符
    if (-not ($resp -match '[#\$]')) {
        $resp = Read-Telnet -Stream $stream -TimeoutSec 10 -WaitFor "#"
        Write-Host $resp
    }

    Write-Log "已登录板端"

    # 1) 创建挂载点
    Send-Command -Stream $stream -Command "mkdir -p $NfsMount" `
                 -Marker $MARKER_CMD -TimeoutSec 10 | Out-Null

    # 2) 挂载 NFS（已挂载时忽略错误）
    $mountOut = Send-Command -Stream $stream `
        -Command "umount $NfsMount 2>/dev/null; mount -t nfs -o nolock $NfsSource $NfsMount" `
        -Marker $MARKER_CMD -TimeoutSec 30
    Write-Log "NFS 挂载完成"

    # 3) 清理旧输出文件
    Send-Command -Stream $stream -Command "cd $TestDir && rm -f out.1 out.2" `
                 -Marker $MARKER_CMD -TimeoutSec 10 | Out-Null

    # 4) 执行测试
    Write-Log "执行 ./test（超时 ${TestTimeoutSec}s）..."
    $testOut = Send-Command -Stream $stream -Command "cd $TestDir && ./test" `
                            -Marker $MARKER_CMD -TimeoutSec $TestTimeoutSec
    Write-Host $testOut

    # 5) MD5 对比
    Write-Log "计算 MD5..."
    Send-Text -Stream $stream -Text "md5sum $TestDir/out.1 $TestDir/out.2`r`n"
    Start-Sleep -Milliseconds 500
    Send-Text -Stream $stream -Text "echo '$MARKER_MD5'`r`n"
    $md5Output = Read-Telnet -Stream $stream -TimeoutSec 30 -WaitFor $MARKER_MD5
    Write-Host $md5Output

    # 解析 MD5
    $md5Pattern  = '([0-9a-f]{32})\s+'
    $md5Matches  = [regex]::Matches($md5Output, $md5Pattern)

    if ($md5Matches.Count -ge 2) {
        $md5_1 = $md5Matches[0].Groups[1].Value
        $md5_2 = $md5Matches[1].Groups[1].Value
        Write-Log "out.1 MD5: $md5_1"
        Write-Log "out.2 MD5: $md5_2"

        if ($md5_1 -eq $md5_2) {
            Write-Log "结果: MD5 一致 ✓"
            $exitCode = 0
        } else {
            Write-Log "结果: MD5 不一致 ✗"
            $exitCode = 1
        }
    } else {
        Write-Log "错误: 无法解析 MD5 输出"
        $exitCode = 2
    }

    Send-Text -Stream $stream -Text "exit`r`n"
    $client.Close()
    exit $exitCode

} catch {
    Write-Log "异常: $_"
    if ($client) { $client.Close() }
    exit 3
}
