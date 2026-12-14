@echo off
chcp 936 >nul
setlocal
title 烧写 MCS 到 SPI Flash

set "DIR=%~dp0"
set "SELF_BAT=%~f0"
set "MCS=%DIR%..\02_FPGA镜像\jh_325t_a_factory.mcs"
set "FLASH_TYPE=mx25l25673g-spi-x1_x2_x4"
set "FREQ=15000000"

:: ========== 手动修改路径：将本文件后缀改为 .txt 用记事本打开，改完改回 .bat ==========
set "VIVADO_BIN=C:\Xilinx\Vivado\2023.1\bin"
set "VITIS_BIN=C:\Xilinx\Vitis\2023.1\bin"
:: ====================================================================================
set "LOG=%TEMP%\program_flash_last.log"

set "PS_EXE=powershell"
where pwsh >nul 2>&1 && set "PS_EXE=pwsh"
%PS_EXE% -NoProfile -ExecutionPolicy Bypass -Command "$c=[IO.File]::ReadAllText($env:SELF_BAT,[Text.Encoding]::GetEncoding(936)); $i=$c.LastIndexOf('#==='+'PS_BEGIN==='); Invoke-Expression $c.Substring($i)"
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%

#===PS_BEGIN===
$ErrorActionPreference = 'Stop'

function Test-HwServer {
    try {
        $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
        return (@($listeners | Where-Object { $_.Port -eq 3121 }).Count -gt 0)
    } catch {
        return $false
    }
}

function Write-ProgressBar([int]$pct, [string]$stage, [int]$sec) {
    if ($pct -lt 0) { $pct = 0 }
    if ($pct -gt 100) { $pct = 100 }
    $filled = [int]([math]::Round($pct * 30 / 100))
    $bar = ('#' * $filled) + ('-' * (30 - $filled))
    Write-Host -NoNewline ("`r[{0}] {1,3}%  {2} ({3}s)      " -f $bar, $pct, $stage, $sec)
}

try {
    $mcs = $env:MCS
    $flashType = $env:FLASH_TYPE
    $freq = $env:FREQ
    $vivadoBin = $env:VIVADO_BIN
    $vitisBin = $env:VITIS_BIN
    $logPath = $env:LOG

    if (-not [IO.File]::Exists($mcs)) {
        Write-Host ("[错误] 找不到镜像文件: " + $mcs) -ForegroundColor Red
        exit 1
    }
    if (-not [IO.File]::Exists([IO.Path]::Combine($vivadoBin, 'hw_server.bat'))) {
        Write-Host ("[错误] 在配置目录未找到 hw_server.bat: " + $vivadoBin) -ForegroundColor Red
        Write-Host '请先将本脚本后缀由 .bat 改为 .txt，用记事本打开修改顶部 VIVADO_BIN 路径，保存后改回 .bat。' -ForegroundColor Yellow
        exit 1
    }
    if (-not [IO.File]::Exists([IO.Path]::Combine($vitisBin, 'program_flash.bat'))) {
        Write-Host ("[错误] 在配置目录未找到 program_flash.bat: " + $vitisBin) -ForegroundColor Red
        Write-Host '请先将本脚本后缀由 .bat 改为 .txt，用记事本打开修改顶部 VITIS_BIN 路径，保存后改回 .bat。' -ForegroundColor Yellow
        exit 1
    }

    Write-Host '板卡: JH-325T-A V0.2 | 镜像: jh_325t_a_factory.mcs'
    Write-Host ''

    # 1. 启动或复用 hw_server（纯后台，不改变当前窗口状态）
    $ownSrv = $false
    if (-not (Test-HwServer)) {
        Write-Host '[1/2] 启动 hw_server...'
        $hpsi = New-Object System.Diagnostics.ProcessStartInfo
        $hpsi.FileName = 'cmd.exe'
        $hpsi.Arguments = '/c ""' + [IO.Path]::Combine($vivadoBin, 'hw_server.bat') + '" >nul 2>&1"'
        $hpsi.UseShellExecute = $false
        $hpsi.CreateNoWindow = $true
        [void][System.Diagnostics.Process]::Start($hpsi)
        $ownSrv = $true
        for ($i = 0; $i -lt 30; $i++) {
            Start-Sleep -Milliseconds 500
            if (Test-HwServer) { break }
        }
    } else {
        Write-Host '[1/2] 复用已有 hw_server'
    }

    # 2. 执行 program_flash 并在下方实时刷新进度条
    Write-Host '[2/2] 开始烧写 Flash...'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/c ""' + [IO.Path]::Combine($vitisBin, 'program_flash.bat') + '" -f "' + $mcs + '" -flash_type ' + $flashType + ' -offset 0 -frequency ' + $freq + ' -url tcp:localhost:3121 2>&1"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.CreateNoWindow = $true

    $p = [System.Diagnostics.Process]::Start($psi)
    $buf = New-Object char[] 256
    $task = $p.StandardOutput.ReadAsync($buf, 0, 256)
    $log = New-Object System.Text.StringBuilder
    $acc = ''
    $phase = 0
    $pct = 5
    $stage = '正在连接...'

    while ($true) {
        if ($task.Wait(400)) {
            $n = $task.Result
            if ($n -le 0) { break }
            $chunk = -join $buf[0..($n - 1)]
            [void]$log.Append($chunk)
            $acc += $chunk

            if ($acc -match 'Performing Erase') {
                $phase = 1; $stage = '正在擦除...'
                if ($pct -lt 10) { $pct = 10 }
                $acc = $acc.Substring($acc.LastIndexOf('Erase'))
            }
            if ($acc -match 'Erase Operation successful') {
                $phase = 1; $stage = '擦除完成'
                if ($pct -lt 45) { $pct = 45 }
                $acc = ''
            }
            if ($acc -match 'Performing Program') {
                $phase = 2; $stage = '正在写入...'
                if ($pct -lt 48) { $pct = 48 }
                $acc = $acc.Substring($acc.LastIndexOf('Program'))
            }
            if ($acc -match 'Program Operation successful') {
                $phase = 3; $stage = '写入完成'
                $pct = 99
                $acc = ''
            }

            $ms = [regex]::Matches($acc, '(\d{1,3})%')
            if ($ms.Count -gt 0) {
                $m = [int]$ms[$ms.Count - 1].Groups[1].Value
                if ($m -gt 100) { $m = 100 }
                if ($phase -eq 1) {
                    $np = 10 + [int]($m * 0.35)
                    if ($np -gt $pct) { $pct = $np }
                } elseif ($phase -eq 2) {
                    $np = 48 + [int]($m * 0.50)
                    if ($np -gt $pct) { $pct = $np }
                }
            }

            if ($acc.Length -gt 512) { $acc = $acc.Substring($acc.Length - 256) }
            $task = $p.StandardOutput.ReadAsync($buf, 0, 256)
        }
        Write-ProgressBar $pct $stage ([int]$sw.Elapsed.TotalSeconds)
    }

    $p.WaitForExit()
    $rc = $p.ExitCode
    [System.IO.File]::WriteAllText($logPath, $log.ToString(), [System.Text.Encoding]::UTF8)

    if ($ownSrv) {
        Stop-Process -Name 'hw_server', 'cs_server' -Force -ErrorAction SilentlyContinue
    }

    if ($rc -eq 0) {
        Write-ProgressBar 100 '完成' ([int]$sw.Elapsed.TotalSeconds)
        Write-Host ''
        Write-Host ''
        Write-Host '烧写成功' -ForegroundColor Green
    } else {
        Write-Host ''
        Write-Host ''
        Write-Host ("烧写失败（返回码 $rc），详细日志: $logPath") -ForegroundColor Red
    }
    exit $rc
} catch {
    Write-Host ''
    Write-Host ("[错误] 脚本运行异常: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
