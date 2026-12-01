[CmdletBinding()]
param(
    [ValidateRange(1, 90)][int]$Seconds = 90,
    [switch]$DefinitionsOnly,
    [string]$TestConfigPath
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Windows 10+: atomic creation-time Job assignment prevents an unowned suspended
# child if the guardian dies between CreateProcess and a later AssignProcess call.
# https://learn.microsoft.com/windows/win32/api/processthreadsapi/nf-processthreadsapi-updateprocthreadattribute
# https://learn.microsoft.com/windows/win32/procthread/job-objects
if (-not ('HavenRemotePreview.OwnedProcess' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Text;
using System.Diagnostics;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;

namespace HavenRemotePreview {
    public sealed class OwnedProcess : IDisposable {
        [StructLayout(LayoutKind.Sequential)] struct BasicLimits {
            public long ProcessTime, JobTime;
            public uint Flags;
            public UIntPtr MinWorkingSet, MaxWorkingSet;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass, SchedulingClass;
        }
        [StructLayout(LayoutKind.Sequential)] struct IoCounters {
            public ulong ReadOperations, WriteOperations, OtherOperations;
            public ulong ReadBytes, WriteBytes, OtherBytes;
        }
        [StructLayout(LayoutKind.Sequential)] struct ExtendedLimits {
            public BasicLimits Basic;
            public IoCounters Io;
            public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
        }
        [StructLayout(LayoutKind.Sequential)] struct StartupInfo {
            public uint Size;
            public IntPtr Reserved, Desktop, Title;
            public uint X, Y, XSize, YSize, XChars, YChars, Fill, Flags;
            public ushort ShowWindow, Reserved2Size;
            public IntPtr Reserved2, StdInput, StdOutput, StdError;
        }
        [StructLayout(LayoutKind.Sequential)] struct StartupInfoEx {
            public StartupInfo Startup;
            public IntPtr Attributes;
        }
        [StructLayout(LayoutKind.Sequential)] struct ProcessInfo {
            public IntPtr Process, Thread;
            public uint ProcessId, ThreadId;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern IntPtr CreateJobObjectW(IntPtr security, string name);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool SetInformationJobObject(IntPtr job, int kind, ref ExtendedLimits info, uint size);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, uint flags, ref IntPtr size);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr attribute, IntPtr value, IntPtr size, IntPtr previous, IntPtr returned);
        [DllImport("kernel32.dll")]
        static extern void DeleteProcThreadAttributeList(IntPtr list);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool CreateProcessW(string app, StringBuilder command, IntPtr processSecurity, IntPtr threadSecurity, bool inherit, uint flags, IntPtr environment, string directory, ref StartupInfoEx startup, out ProcessInfo process);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool inJob);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern uint ResumeThread(IntPtr thread);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool TerminateJobObject(IntPtr job, uint exitCode);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool TerminateProcess(IntPtr process, uint exitCode);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetExitCodeProcess(IntPtr process, out uint exitCode);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool CloseHandle(IntPtr handle);

        readonly object gate = new object();
        IntPtr job, process, thread;
        Timer deadlineTimer;
        bool disposed;
        volatile bool expired;
        readonly Stopwatch clock = new Stopwatch();
        int limitMs;
        public uint ChildId { get; private set; }
        public DateTime StartedUtc { get; private set; }
        public bool Expired { get { return expired; } }
        public long ElapsedMilliseconds { get { return clock.ElapsedMilliseconds; } }

        public static string Quote(string text) {
            if (text == null) text = "";
            StringBuilder result = new StringBuilder("\"");
            int slashes = 0;
            foreach (char ch in text) {
                if (ch == '\\') { slashes++; continue; }
                if (ch == '"') {
                    result.Append('\\', slashes * 2 + 1); result.Append('"');
                } else {
                    result.Append('\\', slashes); result.Append(ch);
                }
                slashes = 0;
            }
            result.Append('\\', slashes * 2); result.Append('"');
            return result.ToString();
        }
        static void Win32Failure(string operation) {
            throw new Win32Exception(Marshal.GetLastWin32Error(), operation);
        }
        public static OwnedProcess StartSuspended(string executable, string[] arguments, string directory, int seconds) {
            if (seconds < 1 || seconds > 90) throw new ArgumentOutOfRangeException("seconds");
            OwnedProcess owner = new OwnedProcess();
            IntPtr list = IntPtr.Zero, jobValue = IntPtr.Zero;
            bool initialized = false;
            try {
                owner.job = CreateJobObjectW(IntPtr.Zero, null); // Non-inheritable, unnamed, sole-owner handle.
                if (owner.job == IntPtr.Zero) Win32Failure("CreateJobObject");
                ExtendedLimits limits = new ExtendedLimits();
                limits.Basic.Flags = 0x00002000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE; no breakaway.
                if (!SetInformationJobObject(owner.job, 9, ref limits, (uint)Marshal.SizeOf(typeof(ExtendedLimits)))) Win32Failure("SetInformationJobObject");
                IntPtr size = IntPtr.Zero;
                InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref size);
                if (size == IntPtr.Zero) Win32Failure("Attribute list size");
                list = Marshal.AllocHGlobal(size);
                if (!InitializeProcThreadAttributeList(list, 1, 0, ref size)) Win32Failure("InitializeProcThreadAttributeList");
                initialized = true;
                jobValue = Marshal.AllocHGlobal(IntPtr.Size);
                Marshal.WriteIntPtr(jobValue, owner.job);
                if (!UpdateProcThreadAttribute(list, 0, new IntPtr(0x0002000D), jobValue, new IntPtr(IntPtr.Size), IntPtr.Zero, IntPtr.Zero)) Win32Failure("Atomic JOB_LIST assignment is required; no unsafe fallback");
                StartupInfoEx startup = new StartupInfoEx();
                startup.Startup.Size = (uint)Marshal.SizeOf(typeof(StartupInfoEx));
                startup.Attributes = list;
                StringBuilder command = new StringBuilder(Quote(executable));
                foreach (string argument in arguments) command.Append(" ").Append(Quote(argument));
                owner.limitMs = checked(seconds * 1000);
                owner.StartedUtc = DateTime.UtcNow;
                owner.clock.Start(); // Includes process creation, suspended setup, and game loading.
                owner.deadlineTimer = new Timer(owner.OnDeadline, null, owner.limitMs, Timeout.Infinite);
                if (owner.expired) throw new TimeoutException("Preview deadline elapsed before creation");
                ProcessInfo info;
                // CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW.
                // NO_WINDOW hides console fixtures; it does not hide the game's GUI window.
                if (!CreateProcessW(executable, command, IntPtr.Zero, IntPtr.Zero, false, 0x08080004, IntPtr.Zero, directory, ref startup, out info)) Win32Failure("CreateProcess with atomic Job membership");
                owner.process = info.Process; owner.thread = info.Thread; owner.ChildId = info.ProcessId;
                bool inJob;
                if (!IsProcessInJob(owner.process, owner.job, out inJob) || !inJob) {
                    TerminateProcess(owner.process, 125); // Exact returned handle, never process-name/PID matching.
                    throw new InvalidOperationException("Child was not in the private Job; child never resumed");
                }
                lock (owner.gate) {
                    if (owner.expired || owner.clock.ElapsedMilliseconds >= owner.limitMs) {
                        owner.expired = true;
                        TerminateJobObject(owner.job, 124);
                        throw new TimeoutException("Preview deadline elapsed during process creation");
                    }
                }
                return owner;
            } catch { owner.Dispose(); throw; }
            finally {
                if (initialized) DeleteProcThreadAttributeList(list);
                if (list != IntPtr.Zero) Marshal.FreeHGlobal(list);
                if (jobValue != IntPtr.Zero) Marshal.FreeHGlobal(jobValue);
            }
        }
        void OnDeadline(object ignored) {
            // Same lock guards timer/Dispose: a queued callback never touches a recycled handle.
            lock (gate) {
                if (disposed || job == IntPtr.Zero) return;
                expired = true;
                if (!TerminateJobObject(job, 124)) { CloseHandle(job); job = IntPtr.Zero; }
            }
        }
        public void Resume() {
            lock (gate) {
                if (disposed || expired || clock.ElapsedMilliseconds >= limitMs) {
                    expired = true;
                    if (job != IntPtr.Zero) TerminateJobObject(job, 124);
                    throw new TimeoutException("Preview deadline elapsed before resume");
                }
                if (ResumeThread(thread) == UInt32.MaxValue) Win32Failure("ResumeThread");
                CloseHandle(thread); thread = IntPtr.Zero;
            }
        }
        public uint WaitForExit() {
            int remaining = Math.Max(0, limitMs - (int)Math.Min(Int32.MaxValue, clock.ElapsedMilliseconds));
            uint wait = WaitForSingleObject(process, (uint)remaining);
            if (wait == 258) { OnDeadline(null); wait = WaitForSingleObject(process, 5000); }
            if (wait != 0) throw new InvalidOperationException("Owned child did not signal exit after deadline");
            uint code;
            if (!GetExitCodeProcess(process, out code)) Win32Failure("GetExitCodeProcess");
            return code;
        }
        public void Dispose() {
            lock (gate) {
                if (disposed) return;
                disposed = true;
                if (deadlineTimer != null) { deadlineTimer.Dispose(); deadlineTimer = null; }
                if (job != IntPtr.Zero) {
                    TerminateJobObject(job, expired ? (uint)124 : (uint)125);
                    CloseHandle(job); job = IntPtr.Zero;
                }
                if (thread != IntPtr.Zero) { CloseHandle(thread); thread = IntPtr.Zero; }
                if (process != IntPtr.Zero) {
                    // Covers even a failed membership check, using only the exact creation handle.
                    if (WaitForSingleObject(process, 0) == 258) TerminateProcess(process, 125);
                    WaitForSingleObject(process, 5000);
                    CloseHandle(process); process = IntPtr.Zero;
                }
            }
        }
    }
}
'@
}
if ($DefinitionsOnly) { return }

$owner = $null
$statusPath = $null
$status = [ordered]@{ state = 'preparing'; guardian_pid = $PID; child_pid = $null; limit_seconds = $Seconds }
$resultCode = 1
function Save-PreviewStatus {
    if ($statusPath) {
        [IO.File]::WriteAllText($statusPath, ($status | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
    }
}
try {
    $holdMs = 0
    $throwAfterResume = $false
    if ($TestConfigPath) {
        # Test-only dependency injection; never selected by the public .cmd launcher.
        $config = Get-Content -LiteralPath $TestConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $executable = [IO.Path]::GetFullPath([string]$config.executable)
        $arguments = [string[]]@($config.arguments)
        $workingDirectory = [IO.Path]::GetFullPath([string]$config.working_directory)
        $statusPath = [IO.Path]::GetFullPath([string]$config.status_path)
        if ($config.PSObject.Properties.Name -contains 'hold_suspended_ms') { $holdMs = [int]$config.hold_suspended_ms }
        if ($config.PSObject.Properties.Name -contains 'throw_after_resume') { $throwAfterResume = [bool]$config.throw_after_resume }
    } else {
        $projectRoot = Split-Path -Parent $PSScriptRoot
        $previewRoot = Join-Path $projectRoot ('saves\remote-preview\' + [Guid]::NewGuid().ToString('N'))
        $runtimeDirectory = Join-Path $previewRoot 'build'
        $isolatedSaveDirectory = Join-Path $previewRoot 'saves'
        New-Item -ItemType Directory -Path $runtimeDirectory, $isolatedSaveDirectory -Force | Out-Null
        $statusPath = Join-Path $previewRoot 'guardian-status.json'
        $status.preview_directory = $previewRoot
        $status.save_directory = $isolatedSaveDirectory
        $sourceExe = Join-Path $projectRoot 'build\HavenExpedition.exe'
        $sourcePck = Join-Path $projectRoot 'build\HavenExpedition.pck'
        if (-not (Test-Path -LiteralPath $sourceExe -PathType Leaf) -or -not (Test-Path -LiteralPath $sourcePck -PathType Leaf)) {
            throw 'Release EXE/PCK missing. No development/editor or unguarded launch fallback is permitted.'
        }
        $executable = Join-Path $runtimeDirectory 'HavenExpedition.exe'
        Copy-Item -LiteralPath $sourceExe -Destination $executable
        Copy-Item -LiteralPath $sourcePck -Destination (Join-Path $runtimeDirectory 'HavenExpedition.pck')
        $sourceSave = Join-Path $projectRoot 'saves\slot1.json'
        $status.copied_existing_save = Test-Path -LiteralPath $sourceSave -PathType Leaf
        if ($status.copied_existing_save) {
            Copy-Item -LiteralPath $sourceSave -Destination (Join-Path $isolatedSaveDirectory 'slot1.json')
        }
        $workingDirectory = $runtimeDirectory
        $arguments = [string[]]@('--', '--remote-preview', ('--preview-seconds=' + $Seconds), ('--preview-save-dir=' + $isolatedSaveDirectory))
    }
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) { throw 'Preview executable does not exist.' }
    if (-not (Test-Path -LiteralPath $workingDirectory -PathType Container)) { throw 'Preview working directory does not exist.' }
    $status.executable = $executable
    $status.arguments = $arguments
    Save-PreviewStatus
    $owner = [HavenRemotePreview.OwnedProcess]::StartSuspended($executable, $arguments, $workingDirectory, $Seconds)
    $status.child_pid = [long]$owner.ChildId
    $status.child_started_utc = $owner.StartedUtc.ToString('o')
    $status.deadline_utc = $owner.StartedUtc.AddSeconds($Seconds).ToString('o')
    $status.state = 'created_suspended_in_private_job'
    Save-PreviewStatus
    if ($holdMs -gt 0) { Start-Sleep -Milliseconds $holdMs }
    $owner.Resume()
    $status.state = 'running'
    Save-PreviewStatus
    if ($throwAfterResume) { throw 'Deliberate test exception after resume.' }
    $status.child_exit_code = [long]$owner.WaitForExit()
    $status.state = if ($owner.Expired) { 'timeout' } else { 'natural_exit' }
    $resultCode = 0
} catch {
    $status.state = 'failed'
    $status.error = $_.Exception.Message
    [Console]::Error.WriteLine('Remote preview failed safely: ' + $_.Exception.Message)
} finally {
    if ($owner) {
        $status.elapsed_from_child_start_ms = $owner.ElapsedMilliseconds
        $owner.Dispose() # Also terminates owned descendants when the main child exits naturally.
    }
    $status.finished_utc = [DateTime]::UtcNow.ToString('o')
    try { Save-PreviewStatus } catch { [Console]::Error.WriteLine('Could not write preview status: ' + $_.Exception.Message) }
}
exit $resultCode
