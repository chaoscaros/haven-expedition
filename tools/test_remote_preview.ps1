[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Run under Windows PowerShell 5.1 so Add-Type produces a stand-alone .NET
# Framework WindowsApplication fixture. It has no window/UI and only writes test files.
if ($PSVersionTable.PSEdition -ne 'Desktop') {
    throw 'Run this test with WindowsPowerShell\v1.0\powershell.exe, not pwsh.'
}
$launcher = Join-Path $PSScriptRoot 'remote_preview.ps1'
. $launcher -DefinitionsOnly
$testRoot = Join-Path $PSScriptRoot ('test-fixtures\remote-preview\' + [Guid]::NewGuid().ToString('N') + '\case with spaces ' + [char]0x8fdc + [char]0x7a0b)
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null
$fixture = Join-Path $testRoot 'HavenPreviewFixture.exe'
$shell = Join-Path $PSHOME 'powershell.exe'
$checks = [Collections.Generic.List[object]]::new()
$ownedGuardians = [Collections.Generic.List[Diagnostics.Process]]::new()
$ownedStandalone = [Collections.Generic.List[Diagnostics.Process]]::new()
$realSave = Join-Path (Split-Path -Parent $PSScriptRoot) 'saves\slot1.json'
$realSaveHash = if (Test-Path -LiteralPath $realSave) { (Get-FileHash -LiteralPath $realSave -Algorithm SHA256).Hash } else { $null }

Add-Type -Language CSharp -OutputType WindowsApplication -OutputAssembly $fixture -TypeDefinition @'
using System;
using System.IO;
using System.Diagnostics;
using System.Threading;
class HavenPreviewFixture {
    static string Option(string[] args, string name, string fallback) {
        string prefix = "--" + name + "=";
        foreach (string a in args) if (a.StartsWith(prefix)) return a.Substring(prefix.Length);
        return fallback;
    }
    static string Quote(string s) { return "\"" + s.Replace("\"", "\\\"") + "\""; }
    [STAThread] static void Main(string[] args) {
        string preview = Option(args, "preview-save-dir", "");
        string marker = Option(args, "marker", preview.Length > 0 ? Path.Combine(preview,"fixture-marker.txt") : "");
        if (marker.Length == 0) return;
        Directory.CreateDirectory(Path.GetDirectoryName(marker));
        File.WriteAllLines(marker,args);
        File.WriteAllText(marker+".pid",Process.GetCurrentProcess().Id.ToString());
        if (preview.Length > 0) {
            string slot = Path.Combine(preview,"slot1.json");
            if (File.Exists(slot)) File.Copy(slot,Path.Combine(preview,"copied-input.json"),true);
            File.WriteAllText(slot,"fixture writes only the preview copy");
            string legacy = Path.GetFullPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"..","saves"));
            Directory.CreateDirectory(legacy);
            File.WriteAllText(Path.Combine(legacy,"legacy-relative-write.txt"),"isolated legacy fallback");
        }
        string descendant = Option(args,"descendant-marker","");
        if (descendant.Length > 0) {
            ProcessStartInfo info = new ProcessStartInfo(Process.GetCurrentProcess().MainModule.FileName,
                Quote("--marker="+descendant)+" --sleep-ms=30000");
            info.UseShellExecute=false; info.CreateNoWindow=true; info.WindowStyle=ProcessWindowStyle.Hidden;
            Process child=Process.Start(info);
            File.WriteAllText(marker+".descendant-pid",child.Id.ToString());
        }
        Thread.Sleep(Int32.Parse(Option(args,"sleep-ms","30000")));
    }
}
'@

function Check([bool]$condition, [string]$message) {
    $checks.Add([ordered]@{ ok = $condition; description = $message })
    if (-not $condition) { throw ('CHECK FAILED: ' + $message) }
    Write-Output ('PASS: ' + $message)
}
function Native-Line([string[]]$items) {
    return (($items | ForEach-Object { [HavenRemotePreview.OwnedProcess]::Quote($_) }) -join ' ')
}
function Start-Guardian([string]$script, [string[]]$extra, [string]$label) {
    $outLog = Join-Path $testRoot ($label + '-stdout.log')
    $errLog = Join-Path $testRoot ($label + '-stderr.log')
    $line = Native-Line (@('-NoLogo','-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',$script) + $extra)
    $childGuardian = Start-Process -FilePath $shell -ArgumentList $line -WindowStyle Hidden -PassThru -RedirectStandardOutput $outLog -RedirectStandardError $errLog
    $null = $childGuardian.Handle # Retain the exact process handle and its exit code on Windows PS 5.1.
    $ownedGuardians.Add($childGuardian)
    return $childGuardian
}
function Config-For([string]$label, [int]$sleepMs = 30000, [hashtable]$extras = @{}) {
    $marker = Join-Path $testRoot ($label + '-marker.txt')
    $status = Join-Path $testRoot ($label + '-status.json')
    $argsForChild = [string[]]@(('--marker=' + $marker), ('--sleep-ms=' + $sleepMs))
    $config = [ordered]@{ executable = $fixture; arguments = $argsForChild; working_directory = $testRoot; status_path = $status }
    foreach ($key in $extras.Keys) { $config[$key] = $extras[$key] }
    $path = Join-Path $testRoot ($label + '-config.json')
    [IO.File]::WriteAllText($path,($config | ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))
    return @{ path = $path; status = $status; marker = $marker }
}
function Wait-Status([string]$path, [string]$state, [int]$timeoutMs = 10000) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.ElapsedMilliseconds -lt $timeoutMs) {
        if (Test-Path -LiteralPath $path) {
            try {
                $item = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($item.state -eq $state) { return $item }
            } catch { }
        }
        Start-Sleep -Milliseconds 25
    }
    throw ('Status not reached: ' + $state + ' at ' + $path)
}
function Alive([int]$processId) {
    try { $p = [Diagnostics.Process]::GetProcessById($processId); return -not $p.HasExited } catch { return $false }
}
function Wait-Gone([int]$processId, [int]$timeoutMs = 3000) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ((Alive $processId) -and $clock.ElapsedMilliseconds -lt $timeoutMs) { Start-Sleep -Milliseconds 25 }
    return -not (Alive $processId)
}
function Finish-Guardian([Diagnostics.Process]$process, [int]$timeoutMs = 12000) {
    if (-not $process.WaitForExit($timeoutMs)) { throw ('Guardian exceeded test bound: ' + $process.Id) }
    $process.Refresh()
    return $process.ExitCode
}

$failure = $null
try {
    # A same-name process that belongs to this test, but not to any guardian job.
    $observerMarker = Join-Path $testRoot 'unrelated-same-name-marker.txt'
    $observer = Start-Process -FilePath $fixture -ArgumentList (Native-Line @(('--marker=' + $observerMarker),'--sleep-ms=120000')) -WindowStyle Hidden -PassThru
    $null = $observer.Handle
    $ownedStandalone.Add($observer)

    $c = Config-For 'timeout'
    $g = Start-Guardian $launcher @('-Seconds','2','-TestConfigPath',$c.path) 'timeout'
    $running = Wait-Status $c.status 'running'
    Check (Alive ([int]$running.child_pid)) 'owned dummy is running before timeout'
    Check ((Finish-Guardian $g) -eq 0) 'timeout guardian returns success'
    $done = Get-Content -LiteralPath $c.status -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($done.state -eq 'timeout') 'external timer records timeout'
    Check ($done.elapsed_from_child_start_ms -ge 1850 -and $done.elapsed_from_child_start_ms -lt 4000) 'two-second deadline includes child startup; no extra input required'
    Check (Wait-Gone ([int]$running.child_pid)) 'timeout leaves no owned child'
    Check (-not $observer.HasExited) 'same-name non-owned process survives timeout'

    $c = Config-For 'natural' 180
    $g = Start-Guardian $launcher @('-Seconds','3','-TestConfigPath',$c.path) 'natural'
    Check ((Finish-Guardian $g) -eq 0) 'naturally exiting child returns success'
    $done = Get-Content -LiteralPath $c.status -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($done.state -eq 'natural_exit' -and $done.child_exit_code -eq 0) 'natural exit is distinguished from timeout'
    Check ($done.elapsed_from_child_start_ms -lt 2000) 'guardian does not wait for full deadline after natural exit'

    $c = Config-For 'force-kill'
    $g = Start-Guardian $launcher @('-Seconds','20','-TestConfigPath',$c.path) 'force-kill'
    $running = Wait-Status $c.status 'running'
    Stop-Process -InputObject $g -Force
    Check (Wait-Gone ([int]$running.child_pid)) 'forcibly killed guardian leaves no owned child (OS closes Job)'
    Check (-not $observer.HasExited) 'same-name non-owned process survives guardian hard kill'

    $c = Config-For 'kill-suspended' 30000 @{ hold_suspended_ms = 15000 }
    $g = Start-Guardian $launcher @('-Seconds','20','-TestConfigPath',$c.path) 'kill-suspended'
    $suspended = Wait-Status $c.status 'created_suspended_in_private_job'
    Check (-not (Test-Path -LiteralPath $c.marker)) 'fixture has not executed while held suspended'
    Stop-Process -InputObject $g -Force
    Check (Wait-Gone ([int]$suspended.child_pid)) 'guardian killed before resume leaves no suspended orphan'

    $c = Config-For 'exception' 30000 @{ throw_after_resume = $true }
    $g = Start-Guardian $launcher @('-Seconds','10','-TestConfigPath',$c.path) 'exception'
    Check ((Finish-Guardian $g) -ne 0) 'guardian exception returns failure'
    $done = Get-Content -LiteralPath $c.status -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($done.state -eq 'failed' -and (Wait-Gone ([int]$done.child_pid))) 'guardian exception finally terminates its own child'

    $c = Config-For 'blocked-guardian' 30000 @{ hold_suspended_ms = 3000 }
    $g = Start-Guardian $launcher @('-Seconds','2','-TestConfigPath',$c.path) 'blocked-guardian'
    $suspended = Wait-Status $c.status 'created_suspended_in_private_job'
    Start-Sleep -Milliseconds 2300
    Check (Wait-Gone ([int]$suspended.child_pid) 300) 'native deadline fires while PowerShell guardian is sleeping'
    Check ((Finish-Guardian $g) -ne 0) 'expired suspended child is never resumed'
    Check (-not (Test-Path -LiteralPath $c.marker)) 'expired startup executes no fixture code'

    $descendantMarker = Join-Path $testRoot 'descendant-marker.txt'
    $c = Config-For 'descendant' 30000
    $cfg = Get-Content -LiteralPath $c.path -Raw -Encoding UTF8 | ConvertFrom-Json
    $cfg.arguments += '--descendant-marker=' + $descendantMarker
    [IO.File]::WriteAllText($c.path,($cfg | ConvertTo-Json -Depth 5),[Text.UTF8Encoding]::new($false))
    $g = Start-Guardian $launcher @('-Seconds','2','-TestConfigPath',$c.path) 'descendant'
    Check ((Finish-Guardian $g) -eq 0) 'descendant fixture times out normally'
    Check (Test-Path -LiteralPath ($c.marker + '.descendant-pid')) 'dummy really spawned an owned descendant'
    $descendantPid = [int](Get-Content -LiteralPath ($c.marker + '.descendant-pid'))
    Check (Wait-Gone $descendantPid) 'private Job also terminates owned descendants'

    $c = Config-For 'missing-exe' 100 @{ executable = (Join-Path $testRoot 'does not exist.exe') }
    $g = Start-Guardian $launcher @('-Seconds','2','-TestConfigPath',$c.path) 'missing-exe'
    Check ((Finish-Guardian $g) -ne 0) 'missing executable fails closed'
    $done = Get-Content -LiteralPath $c.status -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($null -eq $done.child_pid -and -not (Test-Path -LiteralPath $c.marker)) 'invalid path starts no child'
    Check (-not $observer.HasExited) 'invalid path cannot kill same-name non-owned process'

    # Exercise the real public-launch preparation path in a fake project whose
    # "release" is only our no-window fixture. Never launch the actual game GUI.
    $fakeRoot = Join-Path $testRoot ('portable project ' + [char]0x4e2d + [char]0x6587)
    New-Item -ItemType Directory -Path (Join-Path $fakeRoot 'tools'),(Join-Path $fakeRoot 'build'),(Join-Path $fakeRoot 'saves') -Force | Out-Null
    $fakeLauncher = Join-Path $fakeRoot 'tools\remote_preview.ps1'
    Copy-Item -LiteralPath $launcher -Destination $fakeLauncher
    Copy-Item -LiteralPath $fixture -Destination (Join-Path $fakeRoot 'build\HavenExpedition.exe')
    [IO.File]::WriteAllText((Join-Path $fakeRoot 'build\HavenExpedition.pck'),'fixture pck; not a game')
    $originalSlot = Join-Path $fakeRoot 'saves\slot1.json'
    [IO.File]::WriteAllText($originalSlot,'{"fixtureOriginal":true}')
    $originalHash = (Get-FileHash -LiteralPath $originalSlot -Algorithm SHA256).Hash
    $g = Start-Guardian $fakeLauncher @('-Seconds','2') 'public-path'
    Check ((Finish-Guardian $g) -eq 0) 'public preparation path handles spaces and Unicode'
    $preview = @(Get-ChildItem -LiteralPath (Join-Path $fakeRoot 'saves\remote-preview') -Directory)[0].FullName
    $done = Get-Content -LiteralPath (Join-Path $preview 'guardian-status.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Check ($done.state -eq 'timeout') 'public launch is guarded by the independent deadline'
    $previewSave = Join-Path $preview 'saves'
    $receivedArgs = [IO.File]::ReadAllLines((Join-Path $previewSave 'fixture-marker.txt'))
    Check ($receivedArgs.Count -eq 4 -and $receivedArgs[0] -eq '--' -and $receivedArgs[1] -eq '--remote-preview' -and $receivedArgs[2] -eq '--preview-seconds=2' -and $receivedArgs[3] -eq ('--preview-save-dir=' + $previewSave)) 'all preview arguments round-trip exactly, including Unicode save path'
    Check ([IO.File]::ReadAllText((Join-Path $previewSave 'copied-input.json')) -eq '{"fixtureOriginal":true}') 'existing slot is copied into the isolated preview'
    Check ([IO.File]::ReadAllText((Join-Path $previewSave 'slot1.json')) -eq 'fixture writes only the preview copy') 'dummy can write preview slot without changing the original'
    Check ((Get-FileHash -LiteralPath $originalSlot -Algorithm SHA256).Hash -eq $originalHash) 'original slot remains byte-identical'
    Check ((Test-Path -LiteralPath (Join-Path $previewSave 'legacy-relative-write.txt')) -and -not (Test-Path -LiteralPath (Join-Path $fakeRoot 'saves\legacy-relative-write.txt'))) 'legacy exe-relative ../saves writes are also isolated'
    Check (Wait-Gone ([int]$done.child_pid)) 'public preview child exits on deadline'
    Check (-not $observer.HasExited) 'same-name non-owned process survives every guardian test'
    if ($realSaveHash) {
        Check ((Get-FileHash -LiteralPath $realSave -Algorithm SHA256).Hash -eq $realSaveHash) 'real project slot1.json is byte-identical before and after tests'
    }
} catch {
    $failure = $_.Exception.Message
    [Console]::Error.WriteLine($failure)
} finally {
    # Clean up only exact Process objects created by this harness, never by name.
    $cleanup = [Collections.Generic.List[object]]::new()
    foreach ($tracked in @($ownedGuardians) + @($ownedStandalone)) {
        try {
            if (-not $tracked.HasExited) { Stop-Process -InputObject $tracked -Force }
            $null = $tracked.WaitForExit(3000)
            $cleanup.Add([ordered]@{ process_id = $tracked.Id; exited = $tracked.HasExited })
        } catch { $cleanup.Add([ordered]@{ process_id = $tracked.Id; cleanup_error = $_.Exception.Message }) }
    }
    $caseStates = @()
    foreach ($statusFile in Get-ChildItem -LiteralPath $testRoot -Filter '*status.json' -Recurse -File) {
        try {
            $stateItem = Get-Content -LiteralPath $statusFile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($stateItem.child_pid) {
                $caseStates += [ordered]@{ status_file = $statusFile.FullName; state = $stateItem.state; child_pid = $stateItem.child_pid; child_alive_after_test = (Alive ([int]$stateItem.child_pid)) }
            }
        } catch { }
    }
    $projectRoot = Split-Path -Parent $PSScriptRoot
    $publicEntry = @(Get-ChildItem -LiteralPath $projectRoot -Filter '*90*.cmd' -File)[0].FullName
    $hashes = @()
    foreach ($source in @($launcher, $PSCommandPath, $publicEntry)) {
        $hashes += [ordered]@{ file = $source; sha256 = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash }
    }
    $report = [ordered]@{
        kind = 'No-window dummy process acceptance; no game GUI or remote-client test'
        completed_utc = [DateTime]::UtcNow.ToString('o')
        powershell = $PSVersionTable.PSVersion.ToString()
        test_root = $testRoot
        checks = @($checks)
        total_checks = $checks.Count
        passed = @($checks | Where-Object { $_.ok }).Count
        failure = $failure
        guardian_and_standalone_cleanup = @($cleanup)
        owned_child_cleanup = $caseStates
        real_save = $realSave
        real_save_sha256_before = $realSaveHash
        real_save_sha256_after = $(if (Test-Path -LiteralPath $realSave) { (Get-FileHash -LiteralPath $realSave -Algorithm SHA256).Hash } else { $null })
        source_hashes = $hashes
        boundary = 'Windows 10+ atomic JOB_LIST is required; unsupported Job setup fails closed. Only no-window test fixtures ran. No actual game GUI or Mac Windows App/RDP mouse behavior was tested. Timing starts before child creation and includes loading; default/max 90 seconds, acceptance timeout 2 seconds.'
        sources = @('https://learn.microsoft.com/windows/win32/api/processthreadsapi/nf-processthreadsapi-updateprocthreadattribute','https://learn.microsoft.com/windows/win32/procthread/job-objects')
    }
    $reportPath = Join-Path $testRoot 'report.json'
    [IO.File]::WriteAllText($reportPath,($report | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $projectRoot 'evidence\remote-preview-guardian-test.json'),($report | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    Write-Output ('REMOTE_PREVIEW_TEST_REPORT ' + $reportPath)
    Write-Output ('REMOTE_PREVIEW_TEST_RESULT passed=' + $report.passed + ' failure=' + $failure)
}
if ($failure) { exit 1 }
exit 0
