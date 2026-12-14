@echo off
chcp 936 >nul
setlocal
title 下载 BIT 到 FPGA（掉电丢失）

set "DIR=%~dp0"
set "SELF_BAT=%~f0"
set "BIT=%DIR%..\02_FPGA镜像\jh_325t_a_factory.bit"
set "TCL=%DIR%prog_bit.tcl"
set "VIVADO_BIN=C:\Xilinx\Vivado\2023.1\bin"
set "LOG=%TEMP%\prog_bit_last.log"

set "PS_EXE=powershell"
where pwsh >nul 2>&1 && set "PS_EXE=pwsh"
%PS_EXE% -NoProfile -ExecutionPolicy Bypass -Command "$c=[IO.File]::ReadAllText($env:SELF_BAT,[Text.Encoding]::GetEncoding(936)); $i=$c.LastIndexOf('#==='+'PS_BEGIN==='); Invoke-Expression $c.Substring($i)"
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

try {
    $bit = $env:BIT
    $tcl = $env:TCL
    $vivadoBin = $env:VIVADO_BIN
    $logPath = $env:LOG
    $selfBat = $env:SELF_BAT

    if (-not (Test-Path $bit)) {
        Write-Host ("[错误] 找不到比特流文件: " + $bit) -ForegroundColor Red
        exit 1
    }
    if (-not (Test-Path $tcl)) {
        Write-Host ("[错误] 找不到 Tcl 脚本: " + $tcl) -ForegroundColor Red
        exit 1
    }

    Write-Host '板卡: JH-325T-A V0.2 | 镜像: jh_325t_a_factory.bit'
    Write-Host ''

    # 1. 检查工具路径，缺失则自动扫描并写回本脚本
    $needScan = (-not (Test-Path (Join-Path $vivadoBin 'vivado.bat'))) -or (-not (Test-Path (Join-Path $vivadoBin 'hw_server.bat')))
    if ($needScan) {
        Write-Host '未在设置路径找到 Vivado，正在自动扫描...'
        $v1 = Find-Tool 'vivado.bat' 'XILINX_VIVADO' 'Vivado'
        if (-not $v1 -or -not (Test-Path (Join-Path $v1 'hw_server.bat'))) {
            $v1 = Find-Tool 'hw_server.bat' 'XILINX_VIVADO' 'Vivado'
        }
        if (-not $v1 -or -not (Test-Path (Join-Path $v1 'vivado.bat'))) {
            Write-Host '[错误] 自动扫描未找到 Vivado，请检查安装路径。' -ForegroundColor Red
            exit 1
        }
        $vivadoBin = $v1
        Write-Host ("  - Vivado: " + $vivadoBin)
        try {
            $enc = [System.Text.Encoding]::GetEncoding(936)
            $txt = [System.IO.File]::ReadAllText($selfBat, $enc)
            $txt = [regex]::Replace($txt, '(?m)^set "VIVADO_BIN=[^"\r\n]*"', ('set "VIVADO_BIN=' + $vivadoBin.Replace('$', '$$') + '"'))
            [System.IO.File]::WriteAllText($selfBat, $txt, $enc)
            Write-Host '已自动更新脚本内工具路径。'
        } catch {
            # 若脚本只读，仅在本次运行使用新路径
        }
        Write-Host ''
    }

    # 2. 启动或复用 hw_server（纯后台，不弹窗口）
    $ownSrv = $false
    if (-not (Test-HwServer)) {
        Write-Host '[1/2] 启动 hw_server（后台运行，不弹窗口）...'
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
        Write-Host '[1/2] 检测到 hw_server 已在运行，直接复用'
    }

    # 3. 执行 Vivado batch 下载 bit 到 FPGA
    Write-Host '[2/2] 下载 bit 到 FPGA ...'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/c ""' + (Join-Path $vivadoBin 'vivado.bat') + '" -mode batch -nojournal -nolog -source "' + $tcl + '" 2>&1"'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.CreateNoWindow = $true

    $p = [System.Diagnostics.Process]::Start($psi)
    $log = New-Object System.Text.StringBuilder
    while (($line = $p.StandardOutput.ReadLine()) -ne $null) {
        Write-Host $line
        [void]$log.AppendLine($line)
    }
    $p.WaitForExit()
    $rc = $p.ExitCode
    [System.IO.File]::WriteAllText($logPath, $log.ToString(), [System.Text.Encoding]::UTF8)

    if ($ownSrv) {
        Stop-Process -Name 'hw_server', 'cs_server' -Force -ErrorAction SilentlyContinue
    }

    Write-Host ''
    if ($rc -eq 0) {
        Write-Host '下载完成（掉电后需要重新下载；长期使用请烧 Flash）' -ForegroundColor Green
    } else {
        Write-Host ("下载失败（返回码 $rc），详细日志: $logPath") -ForegroundColor Red
    }
    exit $rc
} catch {
    Write-Host ''
    Write-Host ("[错误] 脚本运行异常: " + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
