@echo off
chcp 936 >nul
setlocal
title 下载 BIT 到 FPGA（掉电丢失）

set "DIR=%~dp0"
set "SELF_BAT=%~f0"
set "BIT=%DIR%..\02_FPGA镜像\jh_325t_a_factory.bit"
set "TCL=%DIR%prog_bit.tcl"

:: ========== 手动修改路径：将本文件后缀改为 .txt 用记事本打开，改完改回 .bat ==========
set "VIVADO_BIN=C:\Xilinx\Vivado\2023.1\bin"
:: ====================================================================================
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

    if (-not [IO.File]::Exists($bit)) {
        Write-Host ("[错误] 找不到比特流文件: " + $bit) -ForegroundColor Red
        exit 1
    }
    if (-not [IO.File]::Exists($tcl)) {
        Write-Host ("[错误] 找不到 Tcl 脚本: " + $tcl) -ForegroundColor Red
        exit 1
    }
    if (-not [IO.File]::Exists([IO.Path]::Combine($vivadoBin, 'vivado.bat')) -or -not [IO.File]::Exists([IO.Path]::Combine($vivadoBin, 'hw_server.bat'))) {
        Write-Host ("[错误] 在配置目录未找到 vivado.bat 或 hw_server.bat: " + $vivadoBin) -ForegroundColor Red
        Write-Host '请先将本脚本后缀由 .bat 改为 .txt，用记事本打开修改顶部 VIVADO_BIN 路径，保存后改回 .bat。' -ForegroundColor Yellow
        exit 1
    }

    Write-Host '板卡: JH-325T-A V0.2 | 镜像: jh_325t_a_factory.bit'
    Write-Host ''

    # 1. 启动或复用 hw_server（纯后台，不弹窗口）
    $ownSrv = $false
    if (-not (Test-HwServer)) {
        Write-Host '[1/2] 启动 hw_server（后台运行，不弹窗口）...'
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
        Write-Host '[1/2] 检测到 hw_server 已在运行，直接复用'
    }

    # 2. 执行 Vivado batch 下载 bit 到 FPGA
    Write-Host '[2/2] 下载 bit 到 FPGA ...'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/c ""' + [IO.Path]::Combine($vivadoBin, 'vivado.bat') + '" -mode batch -nojournal -nolog -source "' + $tcl + '" 2>&1"'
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
