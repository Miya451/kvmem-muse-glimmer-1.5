# Single-user Muse Glimmer server. Bind only to loopback, with local disk spill.
[CmdletBinding()]
param(
    [string]$Model = '',
    [ValidateRange(1,65535)][int]$Port = 8080,
    [ValidateRange(0,16)][int]$KVMemSessions = 4,
    [ValidateRange(128,1048576)][int]$Context = 1048576,
    [ValidateRange(2560,1048576)][int]$Window = 128000,
    [ValidateRange(0,1048576)][int]$SoloWindow = 0,
    [ValidateRange(0,1048576)][int]$SinkTokens = 16384,
    [ValidateRange(-1,1048576)][int]$RecentTokens = 32768,
    [ValidateRange(0,1048576)][int]$Reserve = 8192,
    [ValidateRange(512,4096)][int]$PrefillChunk = 512,
    [ValidateRange(0,15)][int]$DraftTokens = 7,
    [ValidateSet('off','low','medium','high','xhigh')][string]$ReasoningEffort = 'xhigh',
    [ValidateRange(1,2)][int]$MaxConcurrency = 1,
    [ValidateRange(0,1048576)][int]$KVMemDiskMiB = 12800,
    [switch]$Native,
    [switch]$NoVision,
    [switch]$NoPrefixReuse,
    [switch]$AdaptiveDraft,
    [switch]$NoWorkReuse,
    [ValidateRange(1,128)][int]$RecallInterval = 1,
    [ValidateRange(0,127)][int]$QueryProbe = 0,
    [ValidateRange(0,1000)][int]$QueryCosine = 500,
    [switch]$CpuQueryProbe,
    [switch]$GpuQueryProbe,
    [switch]$VerifyShared,
    [switch]$FreezeRecall,
    [switch]$CompactDecode,
    [string]$RequestLogJsonl = '',
    [ValidateRange(128,8192)][int]$VisionMaxMerged = 3072,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$exe = Join-Path $root 'bin\ninfer-serve.exe'
$defaultModel = Join-Path $root 'models\Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer'
if ($Model) {
    if (-not [System.IO.Path]::IsPathRooted($Model)) {
        $Model = Join-Path $root $Model
    }
} else {
    $Model = $defaultModel
}
$cachePath = Join-Path $root 'cache'

if ($FreezeRecall) {
    Write-Warning '-FreezeRecall is for performance testing only. Do not use it for normal answers.'
}
if ($AdaptiveDraft -and $DraftTokens -le 0) {
    throw '-AdaptiveDraft requires -DraftTokens greater than 0.'
}
if ($CpuQueryProbe -and $GpuQueryProbe) {
    throw '-CpuQueryProbe and -GpuQueryProbe cannot both be enabled.'
}
if ($QueryProbe -gt 0 -and ($Native -or $FreezeRecall -or $QueryProbe -ge $RecallInterval -or $RecallInterval % $QueryProbe -ne 0)) {
    throw '-QueryProbe requires a non-native, non-frozen run with 0 < QueryProbe < RecallInterval and RecallInterval divisible by QueryProbe.'
}
if (-not $PSBoundParameters.ContainsKey('Context') -and $Native) {
    $Context = 262144
}
if ($PSBoundParameters.ContainsKey('SoloWindow') -and $SoloWindow -gt 0 -and ($Native -or $MaxConcurrency -ne 2)) {
    throw '-SoloWindow greater than 0 is only supported for non-Native dual-route KVMem (-MaxConcurrency 2).'
}
if ($PrefillChunk % 128) {
    throw '-PrefillChunk must be a multiple of 128.'
}
if (-not $Native) {
    if ($MaxConcurrency -eq 2 -and -not $PSBoundParameters.ContainsKey('Window')) {
        $Window = 64000
    }
    if ($MaxConcurrency -eq 2 -and -not $Native -and $Window -eq 64000 -and -not $PSBoundParameters.ContainsKey('SoloWindow')) {
        $SoloWindow = 128000
    }
    if ($SoloWindow -gt 0) {
        if ($SoloWindow % 256 -ne 0) { throw '-SoloWindow must be a multiple of 256.' }
        if ($SoloWindow -le $Window) { throw '-SoloWindow must be greater than -Window.' }
        if ($SoloWindow + $Reserve -gt 2 * ($Window + $Reserve)) { throw '-SoloWindow plus -Reserve must not exceed twice -Window plus -Reserve.' }
        if ($SoloWindow + $Reserve -gt $Context) { throw '-SoloWindow plus -Reserve must not exceed -Context.' }
    }
    if ($Window % 256 -or $Window -lt [Math]::Max(2048 + $PrefillChunk, 2 * $PrefillChunk)) {
        throw 'Use an aligned window (multiple of 256). Allow at least 2048 plus one chunk and at least two chunks.'
    }
    if ($SinkTokens % 128) { throw '-SinkTokens must be a multiple of 128.' }
    if ($RecentTokens -ne -1 -and $RecentTokens % 128) { throw '-RecentTokens must be -1 for auto, or a multiple of 128.' }
    if ($Reserve % 256) { throw '-Reserve must be a multiple of 256.' }
    if ($Window + $Reserve -gt 1048576) { throw '-Window plus -Reserve must not exceed 1048576.' }
    if ($Window + $Reserve -gt $Context) { throw '-Window plus -Reserve must not exceed -Context.' }
}

function Get-CommandLine {
    param([string[]]$Parts)
    $builder = [System.Text.StringBuilder]::new()
    foreach ($part in $Parts) {
        if ($builder.Length -gt 0) { [void]$builder.Append(' ') }
        if ($part -match '^[a-zA-Z0-9_\-./:]+$') {
            [void]$builder.Append($part)
        } else {
            [void]$builder.Append('"' + ($part -replace '"', '\"') + '"')
        }
    }
    return $builder.ToString()
}

function Build-Options {
    param([bool]$DiskSupported)
    $options = @($Model,'--host','127.0.0.1','--port',"$Port",'--max-concurrency',"$MaxConcurrency",
                 '--max-context',"$Context",'--prefill-chunk',"$PrefillChunk",'--max-request-mib','32',
                 '--no-cuda-graph','--kv-dtype','int8',
                 '--embedding-residency','host','--default-reasoning-effort',$ReasoningEffort.ToLowerInvariant(),
                 '--thinking-answer-reserve','4096','--default-max-tokens','128000')
    if (-not $Native -and -not $NoPrefixReuse -and $KVMemSessions -gt 0) {
        $options += @('--kvmem-sessions', "$KVMemSessions")
    }
    if (-not $Native -and $KVMemDiskMiB -gt 0 -and $DiskSupported) {
        $options += @('--kvmem-disk-mib', "$KVMemDiskMiB", '--kvmem-disk-path', $cachePath)
    }
    if ($DraftTokens -gt 0) {
        $options += @('--spec','dflash2','--draft-tokens',"$DraftTokens")
        if ($AdaptiveDraft) { $options += '--adaptive-mtp' }
    } else {
        $options += @('--spec','none')
    }
    if ($RequestLogJsonl) {
        $options += @('--request-log-jsonl', $RequestLogJsonl)
    }
    if (-not $NoVision) {
        $options += @('--vision','--vision-residency','overlay','--vision-max-merged',"$VisionMaxMerged")
    }
    if ($NoPrefixReuse) { $options += '--no-prefix-reuse' }
    return $options
}

if ($DryRun) {
    $diskForPreview = (-not $Native -and $KVMemDiskMiB -gt 0)
    $previewParts = @($exe) + (Build-Options -DiskSupported $diskForPreview)
    Write-Output (Get-CommandLine -Parts $previewParts)
    exit 0
}

if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw "Executable not found: $exe. Place ninfer-serve.exe in the bin directory under this script root."
}
if (-not (Test-Path -LiteralPath $Model -PathType Leaf)) {
    throw "Model not found: $Model. Place the model in the models directory under this script root, or specify it with -Model."
}

$oldPath = $env:PATH
$oldKVMem = $env:NINFER_MUSE_KVMEM
$oldWindow = $env:NINFER_MUSE_KVMEM_WINDOW
$oldSink = $env:NINFER_MUSE_KVMEM_SINK
$oldRecent = $env:NINFER_MUSE_KVMEM_RECENT
$oldReserve = $env:NINFER_MUSE_KVMEM_RESERVE
$oldWorkReuse = $env:NINFER_MUSE_KVMEM_WORK_REUSE
$oldRecallInterval = $env:NINFER_MUSE_KVMEM_RECALL_INTERVAL
$oldQueryProbe = $env:NINFER_MUSE_KVMEM_QUERY_PROBE
$oldQueryCosine = $env:NINFER_MUSE_KVMEM_QUERY_COSINE
$oldGpuProbe = $env:NINFER_MUSE_KVMEM_GPU_PROBE
$oldVerifyShared = $env:NINFER_MUSE_KVMEM_VERIFY_SHARED
$oldFreezeRecall = $env:NINFER_MUSE_KVMEM_FREEZE_RECALL
$oldPagedDecode = $env:NINFER_MUSE_KVMEM_PAGED_DECODE
$oldSoloWindow = $env:NINFER_MUSE_KVMEM_SOLO_WINDOW
$rc = 1
try {
    $searchDirs = @()
    $binDir = Join-Path $root 'bin'
    if (Test-Path -LiteralPath $binDir -PathType Container) { $searchDirs += $binDir }
    if ($env:CUDA_PATH) {
        $cudaX64 = Join-Path $env:CUDA_PATH 'bin\x64'
        $cudaBin = Join-Path $env:CUDA_PATH 'bin'
        if (Test-Path -LiteralPath $cudaX64 -PathType Container) { $searchDirs += $cudaX64 }
        if (Test-Path -LiteralPath $cudaBin -PathType Container) { $searchDirs += $cudaBin }
    }
    $systemDir = [Environment]::SystemDirectory
    if ($systemDir -and (Test-Path -LiteralPath $systemDir -PathType Container)) { $searchDirs += $systemDir }
    if ($env:PATH) {
        foreach ($dir in ($env:PATH -split ';')) {
            if ($dir -and (Test-Path -LiteralPath $dir -PathType Container)) { $searchDirs += $dir }
        }
    }
    $pathParts = @()
    foreach ($dir in $searchDirs) { $pathParts += $dir }
    if ($env:PATH) { $pathParts += $env:PATH }
    $env:PATH = $pathParts -join ';'

    function Test-DllPresent {
        param([string[]]$Patterns)
        foreach ($dir in $searchDirs) {
            foreach ($pattern in $Patterns) {
                if (Get-ChildItem -LiteralPath $dir -Filter $pattern -ErrorAction SilentlyContinue) { return $true }
            }
        }
        return $false
    }
    $missingHints = @()
    foreach ($pattern in @('avcodec*.dll', 'avformat*.dll', 'avutil*.dll', 'swresample*.dll', 'swscale*.dll')) {
        if (-not (Test-DllPresent @($pattern))) { $missingHints += $pattern }
    }
    foreach ($pattern in @('msvcp140.dll', 'vcruntime140.dll')) {
        if (-not (Test-DllPresent @($pattern))) { $missingHints += $pattern }
    }
    foreach ($pattern in @('cublas64_13.dll', 'cublasLt64_13.dll')) {
        if (-not (Test-DllPresent @($pattern))) { $missingHints += $pattern }
    }
    if (-not (Test-DllPresent @('zlib.dll'))) { $missingHints += 'zlib.dll' }
    if ($missingHints.Count -gt 0) {
        Write-Warning "Missing DLLs may be required: $($missingHints -join ', '). Searched bin, CUDA, the system directory, and PATH directories. Install FFmpeg 8.x LGPL shared build, zlib.dll, CUDA 13 cuBLAS, and the Microsoft Visual C++ runtime, then place DLLs in bin or set CUDA_PATH."
    }

    if ($NoWorkReuse) {
        $env:NINFER_MUSE_KVMEM_WORK_REUSE = '0'
    } else {
        $env:NINFER_MUSE_KVMEM_WORK_REUSE = '1'
    }
    $env:NINFER_MUSE_KVMEM_RECALL_INTERVAL = "$RecallInterval"
    $env:NINFER_MUSE_KVMEM_QUERY_PROBE = "$QueryProbe"
    $env:NINFER_MUSE_KVMEM_QUERY_COSINE = "$QueryCosine"
    $env:NINFER_MUSE_KVMEM_GPU_PROBE = if ($GpuQueryProbe) { '1' } else { '0' }
    $env:NINFER_MUSE_KVMEM_VERIFY_SHARED = if ($VerifyShared) { '1' } else { '0' }
    $env:NINFER_MUSE_KVMEM_FREEZE_RECALL = if ($FreezeRecall) { '1' } else { '0' }
    $env:NINFER_MUSE_KVMEM_PAGED_DECODE = if ($CompactDecode) { '0' } else { '1' }
    if ($Native) {
        $env:NINFER_MUSE_KVMEM = '0'
        Remove-Item Env:NINFER_MUSE_KVMEM_SOLO_WINDOW -ErrorAction SilentlyContinue
        Remove-Item Env:NINFER_MUSE_KVMEM_WINDOW -ErrorAction SilentlyContinue
        Remove-Item Env:NINFER_MUSE_KVMEM_SINK -ErrorAction SilentlyContinue
        Remove-Item Env:NINFER_MUSE_KVMEM_RECENT -ErrorAction SilentlyContinue
        Remove-Item Env:NINFER_MUSE_KVMEM_RESERVE -ErrorAction SilentlyContinue
    } else {
        $env:NINFER_MUSE_KVMEM = '1'
        $env:NINFER_MUSE_KVMEM_WINDOW = "$Window"
        $env:NINFER_MUSE_KVMEM_SINK = "$SinkTokens"
        if ($RecentTokens -ge 0) { $env:NINFER_MUSE_KVMEM_RECENT = "$RecentTokens" }
        else { Remove-Item Env:NINFER_MUSE_KVMEM_RECENT -ErrorAction SilentlyContinue }
        $env:NINFER_MUSE_KVMEM_RESERVE = "$Reserve"
        $env:NINFER_MUSE_KVMEM_SOLO_WINDOW = "$SoloWindow"
    }
    $diskSupported = $false
    if (-not $Native -and $KVMemDiskMiB -gt 0) {
        $helpText = (& $exe --help 2>&1 | Out-String)
        $diskSupported = $helpText.Contains('--kvmem-disk-mib') -and $helpText.Contains('--kvmem-disk-path')
        if ($diskSupported) {
            New-Item -ItemType Directory -Path $cachePath -Force | Out-Null
        } elseif ($MaxConcurrency -gt 1) {
            throw 'Dual concurrency (-MaxConcurrency 2) requires an exe that supports --kvmem-disk-mib and --kvmem-disk-path. Use -MaxConcurrency 1 for a single route with this exe.'
        } else {
            Write-Warning 'This exe does not support --kvmem-disk-mib and --kvmem-disk-path. Skipping the disk options and not creating the cache directory.'
        }
    }
    $options = Build-Options -DiskSupported $diskSupported
    & $exe @options
    $rc = $LASTEXITCODE
} finally {
    if ($null -eq $oldKVMem) { Remove-Item Env:NINFER_MUSE_KVMEM -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM = $oldKVMem }
    if ($null -eq $oldWindow) { Remove-Item Env:NINFER_MUSE_KVMEM_WINDOW -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_WINDOW = $oldWindow }
    if ($null -eq $oldSink) { Remove-Item Env:NINFER_MUSE_KVMEM_SINK -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_SINK = $oldSink }
    if ($null -eq $oldRecent) { Remove-Item Env:NINFER_MUSE_KVMEM_RECENT -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_RECENT = $oldRecent }
    if ($null -eq $oldReserve) { Remove-Item Env:NINFER_MUSE_KVMEM_RESERVE -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_RESERVE = $oldReserve }
    if ($null -eq $oldWorkReuse) { Remove-Item Env:NINFER_MUSE_KVMEM_WORK_REUSE -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_WORK_REUSE = $oldWorkReuse }
    if ($null -eq $oldRecallInterval) { Remove-Item Env:NINFER_MUSE_KVMEM_RECALL_INTERVAL -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_RECALL_INTERVAL = $oldRecallInterval }
    if ($null -eq $oldQueryProbe) { Remove-Item Env:NINFER_MUSE_KVMEM_QUERY_PROBE -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_QUERY_PROBE = $oldQueryProbe }
    if ($null -eq $oldQueryCosine) { Remove-Item Env:NINFER_MUSE_KVMEM_QUERY_COSINE -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_QUERY_COSINE = $oldQueryCosine }
    if ($null -eq $oldGpuProbe) { Remove-Item Env:NINFER_MUSE_KVMEM_GPU_PROBE -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_GPU_PROBE = $oldGpuProbe }
    if ($null -eq $oldVerifyShared) { Remove-Item Env:NINFER_MUSE_KVMEM_VERIFY_SHARED -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_VERIFY_SHARED = $oldVerifyShared }
    if ($null -eq $oldFreezeRecall) { Remove-Item Env:NINFER_MUSE_KVMEM_FREEZE_RECALL -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_FREEZE_RECALL = $oldFreezeRecall }
    if ($null -eq $oldPagedDecode) { Remove-Item Env:NINFER_MUSE_KVMEM_PAGED_DECODE -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_PAGED_DECODE = $oldPagedDecode }
    if ($null -eq $oldSoloWindow) { Remove-Item Env:NINFER_MUSE_KVMEM_SOLO_WINDOW -ErrorAction SilentlyContinue } else { $env:NINFER_MUSE_KVMEM_SOLO_WINDOW = $oldSoloWindow }
    if ($null -eq $oldPath) { Remove-Item Env:PATH -ErrorAction SilentlyContinue } else { $env:PATH = $oldPath }
}
exit $rc
