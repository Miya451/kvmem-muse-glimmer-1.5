[CmdletBinding()]
param(
    [ValidateRange(1, 12)][int]$Jobs = 5,
    [switch]$WithTests,
    [switch]$PrepareOnly,
    [switch]$ConfigureOnly,
    [string]$FFmpegRoot = '.deps\ffmpeg',
    [string]$DepsRoot = '.deps\prefix',
    [string]$MediaRoot = '.deps\media'
)
$ErrorActionPreference = 'Stop'
$root = [System.IO.Path]::GetFullPath($PSScriptRoot)

function Resolve-RootRelativePath {
    param([string]$Path)
    if ([System.IO.Path]::IsPathRooted($Path)) { return [System.IO.Path]::GetFullPath($Path) }
    return [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($root, $Path))
}
function Invoke-Checked {
    param([Parameter(Mandatory)][string]$File, [string[]]$Argument = @(), [string]$Description = $File)
    & $File @Argument
    if ($LASTEXITCODE -ne 0) { throw "$Description failed with exit code $LASTEXITCODE" }
}
function Invoke-Git {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string[]]$Argument, [string]$Description = 'git')
    Invoke-Checked -File 'git' -Argument (@('-C', $Repository) + $Argument) -Description $Description
}
function Get-GitOutput {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string[]]$Argument)
    $output = & git -C $Repository @Argument
    if ($LASTEXITCODE -ne 0) { throw "git failed: $($Argument -join ' ')" }
    return ($output | Select-Object -First 1).Trim()
}
function Test-Hex40 { param([string]$Value); return $Value -match '^[0-9a-fA-F]{40}$' }
function Require-Tool {
    param([Parameter(Mandatory)][string]$Name)
    $found = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $found) { throw "Required tool not found in PATH: $Name" }
    return $found.Source
}
function Ensure-CleanWorktree {
    param([Parameter(Mandatory)][string]$Repository)
    $status = & git -C $Repository status --porcelain
    if ($LASTEXITCODE -ne 0) { throw "git status failed in $Repository" }
    if (@($status).Count -gt 0) { throw "Repository has unclean status and will not be reset or deleted: $Repository" }
    & git -C $Repository diff --quiet
    if ($LASTEXITCODE -ne 0) { throw "Repository has unstaged changes: $Repository" }
    & git -C $Repository diff --cached --quiet
    if ($LASTEXITCODE -ne 0) { throw "Repository has staged changes: $Repository" }
}
function Ensure-NoUntracked {
    param([Parameter(Mandatory)][string]$Repository)
    $status = & git -C $Repository status --porcelain
    if ($LASTEXITCODE -ne 0) { throw "git status failed in $Repository" }
    foreach ($line in @($status)) {
        if ($line -match '^\?\?') { throw "Repository has untracked files: $Repository" }
    }
}
function Prepare-Checkout {
    param([Parameter(Mandatory)][string]$Destination, [Parameter(Mandatory)][string]$Url, [Parameter(Mandatory)][string]$Commit, [Parameter(Mandatory)][string]$Tree, [bool]$RequireClean = $true)
    if ($Url -notmatch '^https://') { throw "Upstream URL must use https: $Url" }
    if (-not (Test-Hex40 $Commit) -or -not (Test-Hex40 $Tree)) { throw "Invalid commit or tree value for $Destination" }
    if (Test-Path -LiteralPath $Destination -PathType Container) {
        $gitDir = & git -C $Destination rev-parse --git-dir 2>$null
        if ($LASTEXITCODE -ne 0 -or -not $gitDir) { throw "Existing directory is not a git checkout and will not be reset or deleted: $Destination" }
        $existingRemote = & git -C $Destination remote get-url origin 2>$null
        if ($LASTEXITCODE -ne 0 -or $existingRemote -ne $Url) { throw "Existing checkout remote does not match upstream.lock.json: $Destination" }
        $currentHead = Get-GitOutput -Repository $Destination -Argument @('rev-parse', 'HEAD')
        if ($currentHead -ne $Commit) {
            if ($RequireClean) { Ensure-CleanWorktree -Repository $Destination } else { Ensure-NoUntracked -Repository $Destination }
            Invoke-Git -Repository $Destination -Argument @('fetch', '--depth', '1', 'origin', $Commit) -Description 'git fetch'
            Invoke-Git -Repository $Destination -Argument @('checkout', $Commit) -Description 'git checkout'
        }
    } else {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
        Invoke-Git -Repository $Destination -Argument @('init') -Description 'git init'
        Invoke-Git -Repository $Destination -Argument @('config', 'core.autocrlf', 'false') -Description 'git config core.autocrlf'
        Invoke-Git -Repository $Destination -Argument @('config', 'core.longpaths', 'true') -Description 'git config core.longpaths'
        Invoke-Git -Repository $Destination -Argument @('remote', 'add', 'origin', $Url) -Description 'git remote add'
        Invoke-Git -Repository $Destination -Argument @('fetch', '--depth', '1', 'origin', $Commit) -Description 'git fetch'
        Invoke-Git -Repository $Destination -Argument @('checkout', $Commit) -Description 'git checkout'
    }
    $head = Get-GitOutput -Repository $Destination -Argument @('rev-parse', 'HEAD')
    if ($head -ne $Commit) { throw "HEAD mismatch in $Destination. Expected $Commit, got $head" }
    $treeValue = Get-GitOutput -Repository $Destination -Argument @('rev-parse', 'HEAD^{tree}')
    if ($treeValue -ne $Tree) { throw "Tree mismatch in $Destination. Expected $Tree, got $treeValue" }
    if ($RequireClean) { Ensure-CleanWorktree -Repository $Destination } else { Ensure-NoUntracked -Repository $Destination }
}
function Apply-Patch {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$PatchPath, [Parameter(Mandatory)][string]$PatchedTree)
    if (-not (Test-Hex40 $PatchedTree)) { throw 'Invalid patched_tree in upstream.lock.json' }
    $status = & git -C $Repository status --porcelain
    if ($LASTEXITCODE -ne 0) { throw "git status failed in $Repository" }
    if (@($status).Count -eq 0) {
        Invoke-Git -Repository $Repository -Argument @('apply', '--index', '--check', $PatchPath) -Description 'git apply --check'
        Invoke-Git -Repository $Repository -Argument @('apply', '--index', $PatchPath) -Description 'git apply'
    } else {
        & git -C $Repository diff --quiet
        if ($LASTEXITCODE -ne 0) { throw 'NInfer checkout has unstaged pollution. Refusing to apply or reset it.' }
        $reverseOk = $true
        & git -C $Repository apply --index --check --reverse $PatchPath 2>$null
        if ($LASTEXITCODE -ne 0) { $reverseOk = $false }
        if (-not $reverseOk) { throw 'NInfer checkout is neither clean nor already patched with the expected patch.' }
    }
    $actualTree = Get-GitOutput -Repository $Repository -Argument @('write-tree')
    if ($actualTree -ne $PatchedTree) { throw "Patched tree mismatch. Expected $PatchedTree, got $actualTree" }
    Ensure-NoUntracked -Repository $Repository
    & git -C $Repository diff --quiet
    if ($LASTEXITCODE -ne 0) { throw 'NInfer checkout has unstaged changes after patch verification.' }
}
$lockPath = Join-Path $root 'upstream.lock.json'
if (-not (Test-Path -LiteralPath $lockPath -PathType Leaf)) { throw "Missing upstream.lock.json at $lockPath" }
$lock = Get-Content -Raw -LiteralPath $lockPath | ConvertFrom-Json
if (-not $lock.ninfer -or -not $lock.kvmem -or -not $lock.patch) { throw 'upstream.lock.json is missing required entries' }
if (-not $lock.ninfer.url -or -not $lock.ninfer.commit -or -not $lock.ninfer.tree -or -not $lock.ninfer.patched_tree) { throw 'upstream.lock.json ninfer entry is incomplete' }
if (-not $lock.kvmem.url -or -not $lock.kvmem.commit -or -not $lock.kvmem.tree) { throw 'upstream.lock.json kvmem entry is incomplete' }
if (-not $lock.patch.path -or -not $lock.patch.sha256) { throw 'upstream.lock.json patch entry is incomplete' }
if ($lock.patch.path -ne 'patches\muse-kvmem.patch' -and $lock.patch.path -ne 'patches/muse-kvmem.patch') { throw 'upstream.lock.json patch.path must be patches/muse-kvmem.patch' }
$ffmpegRootPath = Resolve-RootRelativePath $FFmpegRoot
$depsRootPath = Resolve-RootRelativePath $DepsRoot
$mediaRootPath = Resolve-RootRelativePath $MediaRoot
$workRoot = Join-Path $root '.work'
$ninferRoot = Join-Path $workRoot 'ninfer'
$kvmemRoot = Join-Path $workRoot 'kvmem'
$patchPath = Join-Path $root ($lock.patch.path -replace '/', '\')
Require-Tool 'git' | Out-Null
if (-not (Test-Path -LiteralPath $patchPath -PathType Leaf)) { throw "Patch file not found: $patchPath" }
$actualPatchHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $patchPath).Hash.ToLowerInvariant()
if ($actualPatchHash -ne $lock.patch.sha256.ToLowerInvariant()) { throw "Patch SHA256 mismatch. Expected $($lock.patch.sha256), got $actualPatchHash" }
Prepare-Checkout -Destination $ninferRoot -Url $lock.ninfer.url -Commit $lock.ninfer.commit -Tree $lock.ninfer.tree -RequireClean:$false
Prepare-Checkout -Destination $kvmemRoot -Url $lock.kvmem.url -Commit $lock.kvmem.commit -Tree $lock.kvmem.tree
Apply-Patch -Repository $ninferRoot -PatchPath $patchPath -PatchedTree $lock.ninfer.patched_tree
if ($PrepareOnly) { Write-Host 'Source preparation complete.'; exit 0 }
Require-Tool 'cmake' | Out-Null
Require-Tool 'ninja' | Out-Null
$pythonExe = $null
foreach ($candidate in @('python', 'python3')) {
    $found = Get-Command $candidate -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($found) { $pythonExe = $found.Source; break }
}
if (-not $pythonExe) { throw 'Python 3 not found in PATH' }
if (-not (Get-Command 'cl' -ErrorAction SilentlyContinue)) { throw 'MSVC compiler cl was not found. Run from an MSVC development shell.' }
if (-not (Get-Command 'nvcc' -ErrorAction SilentlyContinue)) { throw 'CUDA compiler nvcc was not found in PATH.' }
if (-not (Test-Path -LiteralPath $ffmpegRootPath -PathType Container)) { throw "FFmpeg root not found: $ffmpegRootPath" }
if (-not (Test-Path -LiteralPath $depsRootPath -PathType Container)) { throw "Deps root not found: $depsRootPath" }
if (-not (Test-Path -LiteralPath $mediaRootPath -PathType Container)) { throw "Media root not found: $mediaRootPath" }
$buildDir = Join-Path $root 'build'
$binDir = Join-Path $root 'bin'
$config = @(
    '-G', 'Ninja',
    '-DCMAKE_BUILD_TYPE=Release',
    '-DCMAKE_CUDA_ARCHITECTURES=120a',
    '-DNINFER_CUDA_PTX=OFF',
    "-DBUILD_TESTING=$(if ($WithTests) { 'ON' } else { 'OFF' })",
    '-DNINFER_BUILD_BENCHMARKS=OFF',
    "-DNINFER_VCPKG_TREE=$ffmpegRootPath",
    "-DNINFER_MEDIA_SOURCES_DIR=$mediaRootPath",
    "-DPython3_EXECUTABLE=$pythonExe",
    '-DCMAKE_TRY_COMPILE_CONFIGURATION=Release',
    "-DCMAKE_PREFIX_PATH=$depsRootPath",
    "-DZLIB_ROOT=$depsRootPath",
    "-DNINFER_MUSE_KVMEM_ROOT=$(Join-Path $kvmemRoot 'kvmem')"
)
Invoke-Checked -File 'cmake' -Argument (@('-S', $ninferRoot, '-B', $buildDir) + $config) -Description 'CMake configuration'
if ($ConfigureOnly) { Write-Host 'CMake configuration complete.'; exit 0 }
$targets = @('ninfer-serve')
if ($WithTests) { $targets += 'ninfer_tests' }
Invoke-Checked -File 'ninja' -Argument (@('-C', $buildDir, '-j', "$Jobs") + $targets) -Description 'Ninja build'
$builtExe = Join-Path $buildDir 'apps\ninfer-serve.exe'
if (-not (Test-Path -LiteralPath $builtExe -PathType Leaf)) { throw "Build did not produce ninfer-serve.exe at $builtExe" }
New-Item -ItemType Directory -Path $binDir -Force | Out-Null
Copy-Item -LiteralPath $builtExe -Destination (Join-Path $binDir 'ninfer-serve.exe') -Force
$ffmpegBin = Join-Path $ffmpegRootPath 'bin'
foreach ($pattern in @('avcodec-*.dll', 'avformat-*.dll', 'avutil-*.dll', 'swscale-*.dll', 'swresample-*.dll')) {
    $dlls = @(Get-ChildItem -LiteralPath $ffmpegBin -Filter $pattern -File -ErrorAction Stop)
    if ($dlls.Count -eq 0) { throw "FFmpeg DLL not found in ${ffmpegBin}: $pattern" }
    foreach ($dll in $dlls) { Copy-Item -LiteralPath $dll.FullName -Destination (Join-Path $binDir $dll.Name) -Force }
}
$zlibDll = Join-Path (Join-Path $depsRootPath 'bin') 'zlib.dll'
if (-not (Test-Path -LiteralPath $zlibDll -PathType Leaf)) { throw "zlib.dll not found at $zlibDll" }
Copy-Item -LiteralPath $zlibDll -Destination (Join-Path $binDir 'zlib.dll') -Force
Write-Host 'Build complete. Runtime files copied to bin.'
