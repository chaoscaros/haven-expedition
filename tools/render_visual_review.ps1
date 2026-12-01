[CmdletBinding()]
param(
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$Label = 'baseline',
    [ValidateSet('World','Game','Expedition','Weather','HUD','Lighting','Facilities','Inventory','Grounding','DrivingClear','DrivingStorm','ExportedTitle')][string]$SceneMode = 'World',
    [ValidateRange(1,30)][int]$WatchdogSeconds = 30,
    [switch]$ProbeOnly,
    [switch]$AllowDisconnected
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$gameRoot = Join-Path $projectRoot 'game'
$outputDirectory = Join-Path $projectRoot ('evidence\private-render-' + $Label)
$godotExecutable = 'D:\GameDevTools\Godot\4.7.2\Godot_v4.7.2-stable_win64_console.exe'
$drivingReview = $SceneMode -in @('DrivingClear','DrivingStorm')
$exportedTitle = $SceneMode -eq 'ExportedTitle'
$releaseExecutable = Join-Path $projectRoot 'build\HavenExpedition.exe'
$releasePack = Join-Path $projectRoot 'build\HavenExpedition.pck'
$reviewScript = switch ($SceneMode) { 'Game' { 'visual_game_review.gd' } 'Expedition' { 'visual_expedition_review.gd' } 'Weather' { 'visual_weather_review.gd' } 'HUD' { 'visual_hud_review.gd' } 'Lighting' { 'visual_lighting_review.gd' } 'Facilities' { 'visual_facility_review.gd' } 'Inventory' { 'visual_inventory_review.gd' } 'Grounding' { 'visual_grounding_review.gd' } 'DrivingClear' { 'visual_driving_review.gd' } 'DrivingStorm' { 'visual_driving_review.gd' } default { 'visual_review.gd' } }
if (($drivingReview -or $exportedTitle) -and [IO.Directory]::Exists($outputDirectory)) { throw 'Acceptance evidence directory already exists; select a new label to preserve prior evidence.' }
if ($exportedTitle -and $WatchdogSeconds -ne 30) { throw 'ExportedTitle uses the independent 30-second watchdog.' }
$formalSavePath = Join-Path $projectRoot 'saves\slot1.json'
[IO.Directory]::CreateDirectory($outputDirectory) | Out-Null

# Reuse the already reviewed atomic Job ownership implementation without editing it.
# Private STARTUPINFO/hidden flags plus a read-only HasExited poll; Job ownership stays intact.
$guardianPath = Join-Path $PSScriptRoot 'remote_preview.ps1'
$guardianSource = [IO.File]::ReadAllText($guardianPath)
$sourceMatch = [regex]::Match($guardianSource, "(?s)Add-Type -Language CSharp -TypeDefinition @'\r?\n(?<source>.*?)\r?\n'@")
if (-not $sourceMatch.Success) { throw 'Reviewed guardian definitions were not found; no fallback launcher is allowed.' }
$ownedSource = $sourceMatch.Groups['source'].Value
$replacements = [ordered]@{
    'namespace HavenRemotePreview {' = 'namespace HavenPrivateRender {'
    'public uint WaitForExit() {' = 'public bool HasExited { get { return WaitForSingleObject(process, 0) == 0; } } public uint WaitForExit() {'
    'string[] arguments, string directory, int seconds)' = 'string[] arguments, string directory, string desktopPath, int seconds)'
    'IntPtr list = IntPtr.Zero, jobValue = IntPtr.Zero;' = 'IntPtr list = IntPtr.Zero, jobValue = IntPtr.Zero, desktopPointer = IntPtr.Zero;'
    'startup.Startup.Size = (uint)Marshal.SizeOf(typeof(StartupInfoEx));' = 'startup.Startup.Size = (uint)Marshal.SizeOf(typeof(StartupInfoEx)); startup.Startup.Desktop = desktopPointer = Marshal.StringToHGlobalUni(desktopPath); startup.Startup.Flags = 0x00000081; startup.Startup.ShowWindow = 0;'
    'if (jobValue != IntPtr.Zero) Marshal.FreeHGlobal(jobValue);' = 'if (jobValue != IntPtr.Zero) Marshal.FreeHGlobal(jobValue); if (desktopPointer != IntPtr.Zero) Marshal.FreeHGlobal(desktopPointer);'
}
foreach ($pair in $replacements.GetEnumerator()) {
    if ([regex]::Matches($ownedSource,[regex]::Escape($pair.Key)).Count -ne 1) { throw "Reviewed guardian source changed at an expected insertion point; refusing launch: $($pair.Key)" }
    $ownedSource = $ownedSource.Replace($pair.Key,$pair.Value)
}
if (-not ('HavenPrivateRender.OwnedProcess' -as [type])) { Add-Type -TypeDefinition $ownedSource -Language CSharp }
if (-not ('HavenPrivateRender.DesktopScope' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Text;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace HavenPrivateRender {
    public sealed class DesktopScope : IDisposable {
        IntPtr desktop;
        public static bool AllowDisconnected { get; set; }
        public const string DisconnectedMarker = "unobserved:WTSDisconnected";
        public string Name { get; private set; }
        public string Station { get; private set; }
        public string Path { get { return Station + "\\" + Name; } }
        [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern IntPtr CreateDesktopW(string name, IntPtr device, IntPtr mode, uint flags, uint access, IntPtr security);
        [DllImport("user32.dll", SetLastError=true)] static extern bool CloseDesktop(IntPtr handle);
        [DllImport("wtsapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool WTSQuerySessionInformationW(IntPtr server, int session, int information, out IntPtr buffer, out int bytes);
        [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr buffer);
        [DllImport("user32.dll", SetLastError=true)] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
        [DllImport("user32.dll")] static extern IntPtr GetProcessWindowStation();
        [DllImport("user32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool GetUserObjectInformationW(IntPtr obj, int index, StringBuilder text, int size, out int needed);
        public static string ObjectName(IntPtr handle) {
            if (handle == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "Get desktop handle");
            int needed; StringBuilder text = new StringBuilder(512);
            if (!GetUserObjectInformationW(handle,2,text,text.Capacity*2,out needed))
                throw new Win32Exception(Marshal.GetLastWin32Error(),"GetUserObjectInformation");
            return text.ToString();
        }
        public static string InputName() {
            IntPtr input = OpenInputDesktop(0,false,1);
            if (input == IntPtr.Zero) {
                int error = Marshal.GetLastWin32Error();
                if (AllowDisconnected && CurrentSessionState() == 4) return DisconnectedMarker;
                throw new Win32Exception(error,"OpenInputDesktop read-only");
            }
            try { return ObjectName(input); } finally { CloseDesktop(input); }
        }
        public static int CurrentSessionState() {
            IntPtr buffer = IntPtr.Zero; int bytes;
            // WTSConnectState (8), current process session, never active console.
            int session = System.Diagnostics.Process.GetCurrentProcess().SessionId;
            try {
                if (!WTSQuerySessionInformationW(IntPtr.Zero,session,8,out buffer,out bytes) || buffer == IntPtr.Zero || bytes < 4)
                    throw new Win32Exception(Marshal.GetLastWin32Error(),"WTSConnectState query");
                return Marshal.ReadInt32(buffer);
            } finally { if (buffer != IntPtr.Zero) WTSFreeMemory(buffer); }
        }
        public DesktopScope() {
            Station = ObjectName(GetProcessWindowStation());
            Name = "HavenRender_" + Guid.NewGuid().ToString("N");
            // READOBJECTS | CREATEWINDOW | CREATEMENU | ENUMERATE | WRITEOBJECTS.
            // Deliberately omit DESKTOP_SWITCHDESKTOP. Never call SwitchDesktop.
            desktop = CreateDesktopW(Name,IntPtr.Zero,IntPtr.Zero,0,0xC7,IntPtr.Zero);
            if (desktop == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(),"CreateDesktop private render surface");
            try {
                if (!ObjectName(desktop).Equals(Name,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("Created desktop name mismatch.");
                if (InputName().Equals(Name,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("Private render desktop must never be input desktop.");
            } catch { Dispose(); throw; }
        }
        public void Dispose() {
            if (desktop != IntPtr.Zero) { CloseDesktop(desktop); desktop=IntPtr.Zero; }
        }
    }
}
'@
}

$desktop = $null
$owner = $null
[HavenPrivateRender.DesktopScope]::AllowDisconnected = [bool]$AllowDisconnected
$status = [ordered]@{
    label=$Label; scene_mode=$SceneMode; state='preparing'; probe_only=[bool]$ProbeOnly; watchdog_seconds=$WatchdogSeconds
    started_utc=[DateTime]::UtcNow.ToString('o'); input_desktop_before=$null; input_desktop_after=$null
    private_desktop=$null; child_pid=$null; child_exit_code=$null; watchdog_expired=$false
    no_switchdesktop_api=$true; input_processing_disabled=$(if ($exportedTitle) { $null } else { -not $drivingReview }); no_player_save=$true
    synthetic_input_only=$drivingReview
    allow_disconnected=[bool]$AllowDisconnected
    main_loaded=($SceneMode -ne 'World')
    exported_default_entry=$exportedTitle; startup_report_validated=$false
    exported_artifacts_before=$null; exported_artifacts_after=$null; exported_artifacts_unchanged=$null
    guardian_source_sha256=(Get-FileHash -LiteralPath $guardianPath -Algorithm SHA256).Hash
    formal_save_sha256_before=$(if ([IO.File]::Exists($formalSavePath)) { (Get-FileHash -LiteralPath $formalSavePath -Algorithm SHA256).Hash } else { $null })
    source_sha256=[ordered]@{
        world=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\world.gd') -Algorithm SHA256).Hash
        vehicle=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\vehicle_visual.gd') -Algorithm SHA256).Hash
        main=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\main.gd') -Algorithm SHA256).Hash
        hud=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\hud.gd') -Algorithm SHA256).Hash
        inventory_view=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\inventory_view.gd') -Algorithm SHA256).Hash
        survival_gauge=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\survival_gauge.gd') -Algorithm SHA256).Hash
        facility_visual=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\facility_visual.gd') -Algorithm SHA256).Hash
        simulation=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\simulation.gd') -Algorithm SHA256).Hash
        weather_visual=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\weather_visual.gd') -Algorithm SHA256).Hash
        weather_model=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\weather_model.gd') -Algorithm SHA256).Hash
        route_planner=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\route_planner.gd') -Algorithm SHA256).Hash
        expedition_sites=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\expedition_sites.gd') -Algorithm SHA256).Hash
        visual_review=$(if ($exportedTitle) { $null } else { (Get-FileHash -LiteralPath (Join-Path $gameRoot ('tests\' + $reviewScript)) -Algorithm SHA256).Hash })
        driving_test_base=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'tests\driving_route_test.gd') -Algorithm SHA256).Hash
    }
    sources=@(
        'https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-createdesktopw',
        'https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/ns-processthreadsapi-startupinfow',
        'https://learn.microsoft.com/en-us/windows/win32/winstation/desktops',
        'https://docs.godotengine.org/en/stable/classes/class_viewport.html'
    )
}
$resultCode = 1
function Get-ExportedArtifactHashes {
    $hashes = [ordered]@{}
    foreach ($entry in @(@('exe',$releaseExecutable),@('pck',$releasePack))) {
        $artifactPath = [string]$entry[1]
        $hashes[[string]$entry[0]] = if ([IO.File]::Exists($artifactPath)) {
            [ordered]@{ path=$artifactPath; bytes=([IO.FileInfo]$artifactPath).Length; sha256=(Get-FileHash -LiteralPath $artifactPath -Algorithm SHA256).Hash }
        } else { $null }
    }
    return $hashes
}
function Get-ArtSourceHashes {
    $hashes = [ordered]@{}
    foreach ($relative in @('scripts\world_art.gd', 'scripts\item_art.gd', 'scripts\home_art.gd', 'scripts\title_scene.gd', 'scripts\title_view.gd', 'scripts\cabin_interior_art.gd', 'scripts\gameplay_hud.gd', 'scripts\field_ui.gd')) {
        $path = Join-Path $gameRoot $relative
        if ([IO.File]::Exists($path)) { $hashes[$relative] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }
    }
    foreach ($folder in @('assets\ui', 'assets\environment', 'assets\home_art', 'assets\vehicle', 'assets\cabin_interior')) {
        Get-ChildItem -LiteralPath (Join-Path $gameRoot $folder) -Recurse -File | Where-Object { $_.Extension -in @('.png','.jpg','.hdr','.glb','.gd','.gdshader','.import','.json') } | Sort-Object FullName | ForEach-Object {
            $hashes[$_.FullName.Substring($gameRoot.Length + 1)] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
        }
    }
    return $hashes
}
$status.art_source_sha256 = Get-ArtSourceHashes
try {
    $status.input_desktop_before = [HavenPrivateRender.DesktopScope]::InputName()
    $desktop = [HavenPrivateRender.DesktopScope]::new()
    $status.private_desktop = $desktop.Path
    if ($ProbeOnly) {
        $status.state = 'private_desktop_permission_verified_no_child_started'
        $resultCode = 0
    } else {
        if ($exportedTitle) {
            if (-not [IO.File]::Exists($releaseExecutable) -or -not [IO.File]::Exists($releasePack)) { throw 'Exported EXE and same-name PCK are required; no source-project fallback is allowed.' }
            $status.exported_artifacts_before = Get-ExportedArtifactHashes
            $launchExecutable = $releaseExecutable
            $launchDirectory = [IO.Path]::GetDirectoryName($releaseExecutable)
            # Default PCK entry only. Never inject --path, --script, or --main-pack.
            $arguments = @('--display-driver','windows','--audio-driver','Dummy','--rendering-method','gl_compatibility','--rendering-driver','opengl3','--resolution','1280x720','--windowed','--disable-vsync','--log-file',(Join-Path $outputDirectory 'godot-native.log'),'--','--remote-preview','--preview-seconds=20','--startup-smoke',('--output-dir=' + $outputDirectory))
        } else {
            if (-not [IO.File]::Exists($godotExecutable)) { throw 'Godot executable is missing.' }
            if (-not [IO.File]::Exists((Join-Path $gameRoot ('tests\' + $reviewScript)))) { throw 'Isolated visual review script is missing.' }
            $launchExecutable = $godotExecutable
            $launchDirectory = $gameRoot
            $arguments = @('--path',$gameRoot,'--display-driver','windows','--audio-driver','Dummy','--rendering-method','gl_compatibility','--rendering-driver','opengl3','--resolution','1280x720','--windowed','--disable-vsync','--log-file',(Join-Path $outputDirectory 'godot-native.log'),'--script',('res://tests/' + $reviewScript),'--',('--output-dir=' + $outputDirectory))
            if ($SceneMode -ne 'World') { $arguments += @('--remote-preview','--preview-seconds=25') }
            if ($drivingReview) { $arguments += $(if ($SceneMode -eq 'DrivingStorm') { '--weather-state=storm' } else { '--weather-state=clear' }) }
        }
        $status.arguments = $arguments
        $status.executable = $launchExecutable
        $status.working_directory = $launchDirectory
        $owner = [HavenPrivateRender.OwnedProcess]::StartSuspended($launchExecutable,[string[]]$arguments,$launchDirectory,$desktop.Path,$WatchdogSeconds)
        $status.child_pid = $owner.ChildId
        if ([HavenPrivateRender.DesktopScope]::InputName() -eq $desktop.Name) { throw 'Refusing to resume on an input desktop.' }
        $status.state='rendering_on_noninput_desktop'
        $owner.Resume()
        while (-not $owner.HasExited) {
            if ([HavenPrivateRender.DesktopScope]::InputName() -eq $desktop.Name) { throw 'Private desktop became input desktop; ending owned job.' }
            Start-Sleep -Milliseconds 200
        }
        $status.child_exit_code = $owner.WaitForExit()
        $status.watchdog_expired = $owner.Expired
        $status.elapsed_ms = $owner.ElapsedMilliseconds
        $status.state = if ($owner.Expired) { 'watchdog_terminated_owned_job' } elseif ($status.child_exit_code -eq 0) { 'completed' } else { 'renderer_failed' }
        $resultCode = if ($status.child_exit_code -eq 0 -and -not $owner.Expired) { 0 } else { 1 }
        if ($drivingReview -and $resultCode -eq 0) {
            $drivingReportPath = Join-Path $outputDirectory 'driving-render-review.json'
            if (-not [IO.File]::Exists($drivingReportPath)) { throw 'Driving run exited without a completed report; early preview expiry is not a pass.' }
            $drivingReport = [IO.File]::ReadAllText($drivingReportPath) | ConvertFrom-Json
            if (-not $drivingReport.completed -or $drivingReport.failures.Count -ne 0) { throw 'Driving assertions did not complete successfully.' }
        }
        if ($SceneMode -eq 'Game' -and $resultCode -eq 0) {
            $gameReportPath = Join-Path $outputDirectory 'game-render-review.json'
            if (-not [IO.File]::Exists($gameReportPath)) { throw 'Game render exited without its completed report; preview timeout is not a pass.' }
            $gameReport = [IO.File]::ReadAllText($gameReportPath) | ConvertFrom-Json
            if ($gameReport.scene -ne 'res://main.tscn' -or $gameReport.renderer -ne 'gl_compatibility' -or $gameReport.save_path_empty -ne $true -or $gameReport.input_processing -ne $false) { throw 'Game render report disagrees with the required isolated production scene.' }
            foreach ($shotLabel in @('game-initial','game-home-close','game-home-interior','game-vehicle-close','game-forest-road','game-building-sample')) {
                $shots = @($gameReport.screenshots | Where-Object { $_.label -eq $shotLabel })
                if ($shots.Count -ne 1 -or $shots[0].grounding.ok -ne $true) { throw "Missing or ungrounded game screenshot: $shotLabel" }
                $imagePath = Join-Path $outputDirectory ($shotLabel + '.png')
                if ([IO.Path]::GetFullPath([string]$shots[0].path) -ine $imagePath -or -not [IO.File]::Exists($imagePath) -or ([IO.FileInfo]$imagePath).Length -lt 100) { throw "Game screenshot file missing: $shotLabel" }
            }
            $status.game_report_validated = $true
        }
        if ($exportedTitle -and $resultCode -eq 0) {
            $reportPath = Join-Path $outputDirectory 'exported-title-review.json'
            if (-not [IO.File]::Exists($reportPath)) { throw 'Exported executable exited without a startup-smoke report; an unsupported old build or automatic preview timeout is not a pass.' }
            $startupReport = [IO.File]::ReadAllText($reportPath) | ConvertFrom-Json
            if ($startupReport.completed -ne $true -or $startupReport.failures.Count -ne 0) { throw 'Exported startup checks did not complete successfully.' }
            foreach ($required in @('ready_world','default_main_scene','native_gl_renderer','title_panel','title_text','start_button','quit_button','save_path_empty','not_started','frames_rendered','screenshot_written','remote_preview','visible_cursor','no_source_override','exported_executable')) {
                $check = $startupReport.checks.PSObject.Properties[$required]
                if ($null -eq $check -or $check.Value -ne $true) { throw "Exported startup check absent or false: $required" }
            }
            if ([int]$startupReport.process_id -ne $owner.ChildId -or [IO.Path]::GetFullPath([string]$startupReport.executable_path) -ine $releaseExecutable) { throw 'Startup report does not identify this owned exported process.' }
            if ($startupReport.save_path -ne '' -or $startupReport.modal_kind -ne 'title' -or $startupReport.renderer -ne 'gl_compatibility' -or $startupReport.input_processing_disabled -ne $true) { throw 'Startup report disagrees with the required title-only isolated state.' }
            $imagePath = Join-Path $outputDirectory 'exported-title.png'
            if ([IO.Path]::GetFullPath([string]$startupReport.image_path) -ine $imagePath -or -not [IO.File]::Exists($imagePath) -or ([IO.FileInfo]$imagePath).Length -lt 100) { throw 'Startup screenshot is missing or outside the expected evidence location.' }
            $status.startup_report_validated = $true
            $status.input_processing_disabled = $true
            $status.startup_report_sha256 = (Get-FileHash -LiteralPath $reportPath -Algorithm SHA256).Hash
            $status.startup_image_sha256 = (Get-FileHash -LiteralPath $imagePath -Algorithm SHA256).Hash
        }
    }
} catch {
    $resultCode = 1
    $status.state='failed_closed'
    $status.error=$_.Exception.Message
} finally {
    if ($owner) { $owner.Dispose() }
    try { $status.input_desktop_after = [HavenPrivateRender.DesktopScope]::InputName() } catch { $status.input_desktop_after='unavailable' }
    if ($desktop) { $desktop.Dispose() }
    $status.source_sha256_after = [ordered]@{
        world=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\world.gd') -Algorithm SHA256).Hash
        vehicle=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\vehicle_visual.gd') -Algorithm SHA256).Hash
        main=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\main.gd') -Algorithm SHA256).Hash
        hud=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\hud.gd') -Algorithm SHA256).Hash
        inventory_view=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\inventory_view.gd') -Algorithm SHA256).Hash
        survival_gauge=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\survival_gauge.gd') -Algorithm SHA256).Hash
        facility_visual=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\facility_visual.gd') -Algorithm SHA256).Hash
        simulation=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\simulation.gd') -Algorithm SHA256).Hash
        weather_visual=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\weather_visual.gd') -Algorithm SHA256).Hash
        weather_model=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\weather_model.gd') -Algorithm SHA256).Hash
        route_planner=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\route_planner.gd') -Algorithm SHA256).Hash
        expedition_sites=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'scripts\expedition_sites.gd') -Algorithm SHA256).Hash
        visual_review=$(if ($exportedTitle) { $null } else { (Get-FileHash -LiteralPath (Join-Path $gameRoot ('tests\' + $reviewScript)) -Algorithm SHA256).Hash })
        driving_test_base=(Get-FileHash -LiteralPath (Join-Path $gameRoot 'tests\driving_route_test.gd') -Algorithm SHA256).Hash
    }
    $status.production_sources_unchanged=($status.source_sha256.world -eq $status.source_sha256_after.world -and $status.source_sha256.vehicle -eq $status.source_sha256_after.vehicle -and $status.source_sha256.main -eq $status.source_sha256_after.main -and $status.source_sha256.hud -eq $status.source_sha256_after.hud -and $status.source_sha256.simulation -eq $status.source_sha256_after.simulation -and $status.source_sha256.expedition_sites -eq $status.source_sha256_after.expedition_sites)
    foreach ($key in @('weather_visual','weather_model','route_planner','survival_gauge','facility_visual','inventory_view')) { if ($status.source_sha256[$key] -ne $status.source_sha256_after[$key]) { $status.production_sources_unchanged=$false } }
    $status.test_sources_unchanged=($status.source_sha256.visual_review -eq $status.source_sha256_after.visual_review -and $status.source_sha256.driving_test_base -eq $status.source_sha256_after.driving_test_base)
    $status.formal_save_sha256_after=$(if ([IO.File]::Exists($formalSavePath)) { (Get-FileHash -LiteralPath $formalSavePath -Algorithm SHA256).Hash } else { $null })
    $status.formal_save_unchanged=($status.formal_save_sha256_before -eq $status.formal_save_sha256_after)
    $status.guardian_source_sha256_after=(Get-FileHash -LiteralPath $guardianPath -Algorithm SHA256).Hash
    $status.guardian_unchanged=($status.guardian_source_sha256 -eq $status.guardian_source_sha256_after)
    $status.art_source_sha256_after = Get-ArtSourceHashes
    $status.art_sources_unchanged = (($status.art_source_sha256 | ConvertTo-Json -Compress) -eq ($status.art_source_sha256_after | ConvertTo-Json -Compress))
    if ($exportedTitle -and -not $ProbeOnly) {
        $status.exported_artifacts_after = Get-ExportedArtifactHashes
        $status.exported_artifacts_unchanged = (($status.exported_artifacts_before | ConvertTo-Json -Depth 5 -Compress) -eq ($status.exported_artifacts_after | ConvertTo-Json -Depth 5 -Compress))
    }
    if (-not $status.art_sources_unchanged) { $status.production_sources_unchanged=$false }
    $status.finished_utc=[DateTime]::UtcNow.ToString('o')
    $status.input_desktop_observed=($status.input_desktop_before -notin @($null,'unavailable',[HavenPrivateRender.DesktopScope]::DisconnectedMarker) -and $status.input_desktop_after -notin @($null,'unavailable',[HavenPrivateRender.DesktopScope]::DisconnectedMarker))
    $status.input_desktop_unchanged=$(if ($status.input_desktop_observed) { $status.input_desktop_before -eq $status.input_desktop_after } else { $null })
    $status.disconnected_private_desktop=($AllowDisconnected -and $status.input_desktop_before -eq [HavenPrivateRender.DesktopScope]::DisconnectedMarker -and $status.input_desktop_after -eq [HavenPrivateRender.DesktopScope]::DisconnectedMarker)
    $status.input_isolation_basis=$(if ($status.disconnected_private_desktop) { 'WTSDisconnected; randomized explicit private desktop; no switch API; input desktop unobserved' } elseif ($status.input_desktop_observed) { 'Observed input desktop before/after; randomized explicit private desktop; no switch API' } else { 'Input desktop not fully observed; mixed or failed probe; inspect state and error' })
    if ($status.child_pid -and $status.state -eq 'completed') { $status.input_isolation_basis += '; runtime probe every 200ms' }
    if (($drivingReview -or $SceneMode -eq 'Game') -and $resultCode -eq 0 -and (-not $status.production_sources_unchanged -or -not $status.test_sources_unchanged -or -not $status.formal_save_unchanged -or -not $status.guardian_unchanged -or (-not $status.input_desktop_unchanged -and -not $status.disconnected_private_desktop))) {
        $status.state='evidence_validation_failed'
        $resultCode=1
    }
    if ($exportedTitle -and -not $ProbeOnly -and $resultCode -eq 0 -and (-not $status.startup_report_validated -or -not $status.exported_artifacts_unchanged -or -not $status.formal_save_unchanged -or -not $status.guardian_unchanged -or (-not $status.input_desktop_unchanged -and -not $status.disconnected_private_desktop))) {
        $status.state='exported_startup_evidence_validation_failed'
        $resultCode=1
    }
    [IO.File]::WriteAllText((Join-Path $outputDirectory 'launcher.json'),($status | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
}
$status | ConvertTo-Json -Depth 8
exit $resultCode
