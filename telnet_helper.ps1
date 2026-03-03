# telnet_helper.ps1
# 通过 Telnet 连接到目标设备，执行 NFS 挂载、测试程序，并比较 out.1 与 out.2 的 MD5 值
# 返回退出码: 0=MD5一致  1=MD5不一致  2=连接/执行错误

param(
    [string]$TelnetHost = "192.168.52.220",
    [int]$TelnetPort   = 23,
    [int]$ConnTimeout  = 60,   # 等待设备上线的最大秒数
    [int]$TestTimeout  = 120   # ./test 程序最大等待秒数
)

# ---------- Telnet IAC 协商处理 ----------
$IAC  = 255; $WILL = 251; $WONT = 252; $DO = 253; $DONT = 254

function Handle-IacNegotiation {
    param([System.Net.Sockets.NetworkStream]$stream)
    $buf = New-Object byte[] 1
    $stream.Read($buf, 0, 1) | Out-Null
    $cmd = $buf[0]
    if ($cmd -in @($DO, $DONT, $WILL, $WONT)) {
        $stream.Read($buf, 0, 1) | Out-Null
        $opt = $buf[0]
        $reply = if ($cmd -eq $DO)   { [byte[]]@($IAC, $WONT, $opt) }
                 elseif ($cmd -eq $WILL) { [byte[]]@($IAC, $DONT, $opt) }
                 else { $null }
        if ($reply) { $stream.Write($reply, 0, $reply.Length) }
    }
    # SB(250)/SE(240) 子选项直接跳过
}

# ---------- 读取流中所有可用数据（处理 IAC 字节）----------
function Read-Stream {
    param(
        [System.Net.Sockets.NetworkStream]$stream,
        [int]$WaitMs = 2000
    )
    $result = [System.Text.StringBuilder]::new()
    $deadline = [DateTime]::UtcNow.AddMilliseconds($WaitMs)
    do {
        $stream.ReadTimeout = 500
        try {
            while ($stream.DataAvailable) {
                $b = $stream.ReadByte()
                if ($b -eq -1) { break }
                if ($b -eq $IAC) {
                    Handle-IacNegotiation $stream
                } elseif ($b -gt 0) {
                    [void]$result.Append([char]$b)
                }
            }
        } catch [System.IO.IOException] { }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    return $result.ToString()
}

# ---------- 发送一行命令 ----------
function Send-Line {
    param(
        [System.Net.Sockets.NetworkStream]$stream,
        [string]$Text,
        [int]$WaitMs = 3000
    )
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($Text + "`r`n")
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush()
    return Read-Stream $stream $WaitMs
}

# ---------- 等待设备上线 ----------
Write-Host "[INFO] 等待设备 $TelnetHost`:$TelnetPort 上线..."
$client = $null
$deadline = [DateTime]::UtcNow.AddSeconds($ConnTimeout)
while ([DateTime]::UtcNow -lt $deadline) {
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $ar = $client.BeginConnect($TelnetHost, $TelnetPort, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(3000, $true)) {
            $client.EndConnect($ar)
            break
        }
        $client.Close(); $client = $null
    } catch {
        if ($client) { $client.Close(); $client = $null }
    }
    Start-Sleep -Seconds 3
}

if (-not $client -or -not $client.Connected) {
    Write-Host "[ERROR] 无法连接到 $TelnetHost`:$TelnetPort（超时 $ConnTimeout 秒）"
    exit 2
}
Write-Host "[INFO] 已连接到 $TelnetHost`:$TelnetPort"

$stream = $client.GetStream()

try {
    # 等待登录提示
    $banner = Read-Stream $stream 5000
    Write-Host "[RECV] $banner"

    # 输入用户名（root，无密码）
    $resp = Send-Line $stream "root" 4000
    Write-Host "[RECV] $resp"

    # 如果出现 Password 提示就发送空行
    if ($resp -imatch "password") {
        $resp = Send-Line $stream "" 3000
        Write-Host "[RECV] $resp"
    }

    # 确认已登录（出现 shell 提示符 #/$）
    if ($resp -notmatch '[$#>]\s*$') {
        $resp2 = Read-Stream $stream 4000
        Write-Host "[RECV] $resp2"
        $resp += $resp2
    }

    # -------- 挂载 NFS --------
    Write-Host "[INFO] 挂载 NFS..."
    $resp = Send-Line $stream "mkdir -p /mnt/nfs && mount -t nfs -o nolock 192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga /mnt/nfs/" 15000
    Write-Host "[RECV] $resp"

    # -------- 进入目标目录 --------
    $resp = Send-Line $stream "cd /mnt/nfs/ip_sdk_265_failed/14400668/" 3000
    Write-Host "[RECV] $resp"

    # -------- 执行测试程序（等待最多 $TestTimeout 秒）--------
    Write-Host "[INFO] 执行 ./test（最多等待 $TestTimeout 秒）..."
    $resp = Send-Line $stream "./test" ($TestTimeout * 1000)
    Write-Host "[RECV] $resp"

    # -------- 获取 MD5 值 --------
    Write-Host "[INFO] 计算 MD5 值..."
    $resp = Send-Line $stream 'echo "###MD5_START###"; md5sum out.1 out.2; echo "###MD5_END###"' 10000
    Write-Host "[RECV] $resp"

    # 解析两个 md5sum 输出行
    $lines = $resp -split "`n" | Where-Object { $_ -match "^[a-f0-9]{32}\s+" }
    if ($lines.Count -lt 2) {
        Write-Host "[ERROR] MD5 输出解析失败，原始输出:`n$resp"
        exit 2
    }

    $md5_1 = ($lines[0] -split "\s+")[0].Trim()
    $md5_2 = ($lines[1] -split "\s+")[0].Trim()

    Write-Host "[INFO] out.1 MD5: $md5_1"
    Write-Host "[INFO] out.2 MD5: $md5_2"

    if ($md5_1 -eq $md5_2) {
        Write-Host "[RESULT] MD5_MATCH — 两个文件一致，继续循环"
        exit 0
    } else {
        Write-Host "[RESULT] MD5_DIFFER — 两个文件不一致，终止测试"
        exit 1
    }

} catch {
    Write-Host "[ERROR] 执行过程中发生异常: $_"
    exit 2
} finally {
    if ($client) { $client.Close() }
}
