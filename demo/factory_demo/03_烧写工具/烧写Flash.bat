@echo off
chcp 936 >nul
setlocal
title 烧写 MCS 到 SPI Flash

set "DIR=%~dp0"
set "SELF_BAT=%~f0"
set "MCS=%DIR%..\02_FPGA镜像\jh_325t_a_factory.mcs"
set "FLASH_TYPE=mx25l25673g-spi-x1_x2_x4"
set "FREQ=15000000"

set "VIVADO_BIN=C:\Xilinx\Vivado\2023.1\bin"
set "VITIS_BIN=C:\Xilinx\Vitis\2023.1\bin"
set "LOG=%TEMP%\program_flash_last.log"

powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=[IO.File]::ReadAllText($env:SELF_BAT,[Text.Encoding]::GetEncoding(936)); $i=$c.LastIndexOf('#==='+'PS_BEGIN==='); Invoke-Expression $c.Substring($i)"
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%

#===PS_BEGIN===
$ErrorActionPreference = 'Stop'

function Find-Tool([string]$exe, [string]$envVar, [string]$folder) {
    $ev = [Environment]::GetEnvironmentVariable($envVar)
    if ($ev -and (Test-Path (Join-Path $ev "bin\$exe"))) {
        return (Join-Path $ev 'bin')
    }
    $cmd = Get-Command $exe -ErrorAction SilentlyContinue
    if ($cmd) {
        return (Split-Path $cmd.Source -Parent)
    }
    $drives = Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Root -match '^[A-Z]:\\$' } | Select-Object -ExpandProperty Root
    $hits = @()
    foreach ($d in $drives) {
        $pats = @(
            "${d}Xilinx\$folder\*\bin\$exe",
            "${d}AMD\$folder\*\bin\$exe",
            "${d}Xilinx\*\$folder\bin\$exe",
            "${d}AMD\*\$folder\bin\$exe",
            "${d}$folder\*\bin\$exe",
            "${d}*\Xilinx\$folder\*\bin\$exe",
            "${d}*\AMD\$folder\*\bin\$exe",
            "${d}*\$folder\*\bin\$exe",
            "${d}*\*\Xilinx\$folder\*\bin\$exe"
        )
        foreach ($p in $pats) {
            $found = Get-Item -Path $p -ErrorAction SilentlyContinue
            if ($found) { $hits += $found }
        }
    }
    if ($hits.Count -gt 0) {
        $best = $hits | Sort-Object { $_.FullName -like '*2023.1*' }, FullName -Descending | Select-Object -First 1
        return $best.DirectoryName
    }
    return $null
}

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
    $selfBat = $env:SELF_BAT

    if (-not (Test-Path $mcs)) {
        Write-Host ("[错误] 找不到镜像文件: " + $mcs) -ForegroundColor Red
        exit 1
    }

    Write-Host '板卡: JH-325T-A V0.2 | 镜像: jh_325t_a_factory.mcs'
    Write-Host ''

    # 1. 检查工具路径，缺失则自动扫描并写回本脚本
    $needScan = (-not (Test-Path (Join-Path $vivadoBin 'hw_server.bat'))) -or (-not (Test-Path (Join-Path $vitisBin 'program_flash.bat')))
    if ($needScan) {
        Write-Host '未在设置路径找到 Vivado/Vitis，正在自动扫描...'
        $v1 = if (Test-Path (Join-Path $vivadoBin 'hw_server.bat')) { $vivadoBin } else { Find-Tool 'hw_server.bat' 'XILINX_VIVADO' 'Vivado' }
        $v2 = if (Test-Path (Join-Path $vitisBin 'program_flash.bat')) { $vitisBin } else { Find-Tool 'program_flash.bat' 'XILINX_VITIS' 'Vitis' }
        if (-not $v1 -and $v2 -and (Test-Path (Join-Path $v2 'hw_server.bat'))) { $v1 = $v2 }
        if (-not $v1 -or -not $v2) {
            Write-Host '[错误] 自动扫描未找到 Vivado 或 Vitis，请检查安装路径。' -ForegroundColor Red
            exit 1
        }
        $vivadoBin = $v1
        $vitisBin = $v2
        Write-Host ("  - Vivado: " + $vivadoBin)
        Write-Host ("  - Vitis:  " + $vitisBin)
        try {
            $enc = [System.Text.Encoding]::GetEncoding(936)
            $txt = [System.IO.File]::ReadAllText($selfBat, $enc)
            $txt = [regex]::Replace($txt, '(?m)^set "VIVADO_BIN=[^"\r\n]*"', ('set "VIVADO_BIN=' + $vivadoBin.Replace('$', '$$') + '"'))
            $txt = [regex]::Replace($txt, '(?m)^set "VITIS_BIN=[^"\r\n]*"', ('set "VITIS_BIN=' + $vitisBin.Replace('$', '$$') + '"'))
            [System.IO.File]::WriteAllText($selfBat, $txt, $enc)
            Write-Host '已自动更新脚本内工具路径。'
        } catch {
            # 若脚本只读，仅在本次运行使用新路径
        }
        Write-Host ''
    }

    # 2. 启动或复用 hw_server（纯后台，不改变当前窗口状态）
    $ownSrv = $false
    if (-not (Test-HwServer)) {
        Write-Host '[1/2] 启动 hw_server...'
        $hpsi = New-Object System.Diagnostics.ProcessStartInfo
        $hpsi.FileName = 'cmd.exe'
        $hpsi.Arguments = '/c ""' + (Join-Path $vivadoBin 'hw_server.bat') + '" >nul 2>&1"'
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

    # 3. 执行 program_flash 并在下方实时刷新进度条
    Write-Host '[2/2] 开始烧写 Flash...'
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/c ""' + (Join-Path $vitisBin 'program_flash.bat') + '" -f "' + $mcs + '" -flash_type ' + $flashType + ' -offset 0 -frequency ' + $freq + ' -url tcp:localhost:3121 2>&1"'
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
