param(
    [Parameter(Mandatory = $false)]
    [string]$HostIp = "192.168.52.220",

    [Parameter(Mandatory = $false)]
    [string]$Username = "root",

    [Parameter(Mandatory = $false)]
    [string]$MountCommand = "mkdir /mnt/nfs;mount -t nfs -o nolock 192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga /mnt/nfs/",

    [Parameter(Mandatory = $false)]
    [string]$TestDir = "/mnt/nfs/ip_sdk_265_failed/14400668/",

    [Parameter(Mandatory = $false)]
    [int]$TimeoutSec = 7200,

    [Parameter(Mandatory = $false)]
    [string]$LogPath = ""
)

$ErrorActionPreference = "Stop"

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] $Message"
}

function Write-Err {
    param([string]$Message)
    Write-Host "[ERROR] $Message"
}

try {
    $null = Get-Command telnet.exe -ErrorAction Stop
}
catch {
    Write-Err "未找到 telnet.exe，请先在 Windows 功能中启用 Telnet Client。"
    exit 30
}

if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path -Path (Get-Location) -ChildPath "telnet_last.log"
}

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$inputFile = Join-Path $env:TEMP ("telnet_input_{0}_{1}.txt" -f $PID, $timestamp)
$outputFile = Join-Path $env:TEMP ("telnet_output_{0}_{1}.txt" -f $PID, $timestamp)

# 输出固定标记，方便本地解析 MD5 和比较结果
$md5Command = 'md5_1=$(md5sum out.1 | awk ''{print $1}''); md5_2=$(md5sum out.2 | awk ''{print $1}''); echo __MD5_1__:$md5_1; echo __MD5_2__:$md5_2; if [ "$md5_1" = "$md5_2" ]; then echo __MD5_RESULT__:EQUAL; else echo __MD5_RESULT__:DIFF; fi'

$inputLines = @(
    $Username,
    "",
    $MountCommand,
    "cd $TestDir || exit 101",
    "./test",
    $md5Command,
    "exit"
)

try {
    [System.IO.File]::WriteAllLines($inputFile, $inputLines, [System.Text.Encoding]::ASCII)

    $cmdArgs = '/d /c telnet {0} < "{1}" > "{2}" 2>&1' -f $HostIp, $inputFile, $outputFile
    $proc = Start-Process -FilePath "cmd.exe" -ArgumentList $cmdArgs -PassThru -WindowStyle Hidden

    if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
        $proc.Kill()
        Write-Err "telnet 执行超时（${TimeoutSec}s）。"
        exit 31
    }

    $output = ""
    if (Test-Path $outputFile) {
        $output = Get-Content -Path $outputFile -Raw -ErrorAction SilentlyContinue
    }

    # telnet 输出可能包含 NUL 字符，先清理再写日志和解析
    $cleanOutput = $output -replace "`0", ""
    Set-Content -Path $LogPath -Value $cleanOutput -Encoding ASCII

    $md5Match1 = [regex]::Matches($cleanOutput, '__MD5_1__:([0-9a-fA-F]{32})')
    $md5Match2 = [regex]::Matches($cleanOutput, '__MD5_2__:([0-9a-fA-F]{32})')
    $resultMatch = [regex]::Matches($cleanOutput, '__MD5_RESULT__:(EQUAL|DIFF)')

    $md5_1 = if ($md5Match1.Count -gt 0) { $md5Match1[$md5Match1.Count - 1].Groups[1].Value.ToLower() } else { "" }
    $md5_2 = if ($md5Match2.Count -gt 0) { $md5Match2[$md5Match2.Count - 1].Groups[1].Value.ToLower() } else { "" }
    $remoteResult = if ($resultMatch.Count -gt 0) { $resultMatch[$resultMatch.Count - 1].Groups[1].Value } else { "" }

    if ([string]::IsNullOrWhiteSpace($md5_1) -or [string]::IsNullOrWhiteSpace($md5_2)) {
        Write-Err "未能从 telnet 输出中提取 MD5 值，请检查日志：$LogPath"
        exit 32
    }

    Write-Info "out.1 md5: $md5_1"
    Write-Info "out.2 md5: $md5_2"

    $isEqual = $false
    if ($remoteResult -eq "EQUAL" -or $md5_1 -eq $md5_2) {
        $isEqual = $true
    }

    if ($isEqual) {
        Write-Info "MD5 一致。"
        exit 0
    }

    Write-Info "MD5 不一致。"
    exit 10
}
catch {
    Write-Err $_.Exception.Message
    exit 40
}
finally {
    Remove-Item -Path $inputFile -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $outputFile -Force -ErrorAction SilentlyContinue
}
