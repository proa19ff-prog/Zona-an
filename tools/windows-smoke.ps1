# Offline, hidden release shell. Check its own HWND even when MainWindowHandle is zero.
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ZonanSmokeWindow {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindowEx(IntPtr parent, IntPtr prev, string cls, string name);
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr handle, out uint id);
    [DllImport("user32.dll")]
    static extern bool PostMessage(IntPtr handle, uint msg, IntPtr wparam, IntPtr lparam);
    public static IntPtr OwnWindow(uint pid) {
        IntPtr h = IntPtr.Zero;
        while ((h = FindWindowEx(IntPtr.Zero,h,"FLUTTER_RUNNER_WIN32_WINDOW","Zonan")) != IntPtr.Zero) {
            uint id; GetWindowThreadProcessId(h, out id);
            if (id == pid) return h;
        }
        return IntPtr.Zero;
    }
    public static bool Close(uint pid) {
        IntPtr h = OwnWindow(pid);
        return h != IntPtr.Zero && PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero);
    }
}
'@

$exe = Get-Item -LiteralPath (Join-Path $PSScriptRoot '../app/build/windows/x64/runner/Release/zonan.exe')
$watch = [Diagnostics.Stopwatch]::StartNew()
$process = Start-Process -FilePath $exe.FullName -WorkingDirectory $exe.DirectoryName -PassThru -WindowStyle Hidden
try {
    do {
        Start-Sleep -Milliseconds 80
        $process.Refresh()
        if ($process.HasExited) { throw "Early exit code $($process.ExitCode)" }
        if ($watch.ElapsedMilliseconds -gt 10000) { throw 'Flutter window missing' }
    } while ([ZonanSmokeWindow]::OwnWindow($process.Id) -eq 0)
    $windowTime = $watch.ElapsedMilliseconds
    Start-Sleep -Seconds 2
    $process.Refresh()
    $cpu = $process.TotalProcessorTime
    $start = $watch.Elapsed.TotalSeconds
    Start-Sleep -Seconds 5
    $process.Refresh()
    $cpuTime = ($process.TotalProcessorTime - $cpu).TotalSeconds
    $load = 100 * $cpuTime / ($watch.Elapsed.TotalSeconds - $start) / [Environment]::ProcessorCount
    $info = [ordered]@{
        WindowHandleMs = $windowTime
        WorkingSetMiB = [Math]::Round($process.WorkingSet64 / 1MB, 1)
        PrivateMiB = [Math]::Round($process.PrivateMemorySize64 / 1MB, 1)
        CpuPercent = [Math]::Round($load, 3)
        TcpSockets = @(Get-NetTCPConnection -OwningProcess $process.Id -ErrorAction SilentlyContinue).Count
        UdpSockets = @(Get-NetUDPEndpoint -OwningProcess $process.Id -ErrorAction SilentlyContinue).Count
    }
    if (![ZonanSmokeWindow]::Close($process.Id) -or !$process.WaitForExit(5000)) {
        throw 'Runner did not close in response to WM_CLOSE'
    }
    $info.ExitCode = $process.ExitCode
    $info | ConvertTo-Json
    if ($process.ExitCode -ne 0) { throw 'Runner exited with an error' }
} finally {
    if (!$process.HasExited) {
        $process.Kill()
        $process.WaitForExit()
    }
    $process.Dispose()
}
