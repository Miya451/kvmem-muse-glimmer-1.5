# Windows x64 build / Windows x64 构建指南

Use a short, writable checkout path. Run the commands below from the folder containing `build.ps1` in PowerShell 7 with the Visual Studio x64 developer environment loaded. A source ZIP works too. Git is still needed for both upstream checkouts.

建议使用较短且可写的目录。请在已加载 Visual Studio x64 开发环境的 PowerShell 7 中进入 `build.ps1` 所在目录。解压源码包后也可以直接在该目录操作，仍需 Git 拉取上游。

## 1. Prepare pinned sources / 固定上游源码

```powershell
.\build.ps1 -PrepareOnly
```

Git fetches the commits in [upstream.lock.json](upstream.lock.json) under `.work/`. The script checks both commit IDs and trees, the SHA-256 of the patch, and the resulting NInfer index tree. The staged NInfer changes are intentional. Repeating the command verifies the same tree. If verification fails, save any local changes and start in a fresh directory.

脚本按版本锁拉取两个上游，核对提交、源码树、补丁摘要及应用后的 Git 树。补丁应用后 NInfer 保留暂存改动属于正常情况。可重复执行。校验失败时请先保存自行修改的文件，再使用新目录复现。

## 2. Toolchain / 工具链

| Tool / 工具 | Reference configuration / 参考配置 |
| --- | --- |
| Windows x64 | MSVC v143 14.44, Windows SDK 10.0.26100.0, x64 Visual C++ runtime |
| NVIDIA | RTX 5070 Ti, compatible driver, [CUDA Toolkit](https://developer.nvidia.com/cuda-toolkit-archive) 13.3 with cuBLAS, target SM 120a, PTX disabled |
| Build tools | Git for Windows, PowerShell 7, CMake 3.28+ (tested with 4.2.3), Ninja, Python 3.11 |

```powershell
Get-Command git, cmake, ninja, python, cl, nvcc
python --version
nvcc --version
$env:CL = "/utf-8 $env:CL"
$env:PYTHONUTF8 = "1"
```

Check that `python` runs a real interpreter and that `CUDA_PATH` points to the selected toolkit. Run the rest in the same shell. Make sure the GPU driver supports that toolkit.

确认 Python 可以执行，`CUDA_PATH` 指向相应版本，驱动与 CUDA 兼容。下列步骤均在同一个终端执行。任一外部命令失败请先处理错误。

## 3. Dependencies / 依赖

The examples use the script's default `.deps/` directories. For existing installations, supply `-FFmpegRoot`, `-DepsRoot` and `-MediaRoot` to every configuration or build invocation. Relative paths are resolved from the script directory.

以下步骤使用默认目录。已有依赖时，可在每次配置和构建时使用上述三个参数分别指定 FFmpeg、压缩库安装前缀和 Mbed TLS 压缩包目录。相对路径以脚本所在目录为准。

### zlib and Zstandard / 压缩库

The following commands fetch source archives on first setup, verify the reference downloads and install the libraries locally. Use a new directory for a fresh setup. The zlib DLL must be named `zlib.dll`.

首次构建时，在新目录下载并校验两个源码压缩包，编译安装共享 zlib 与静态 Zstandard。若摘要不符请停止并核实来源。不要将其他版本的 DLL 改名混用。

```powershell
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force .deps | Out-Null
$prefix = Join-Path $PWD '.deps/prefix'
function Get-CheckedArchive($Url, $File, $Digest) {
    Invoke-WebRequest -Uri $Url -OutFile $File
    if ((Get-FileHash -Algorithm SHA256 $File).Hash -ne $Digest) {
        throw "SHA-256 mismatch for $File"
    }
    Expand-Archive -LiteralPath $File -DestinationPath .deps
}
Get-CheckedArchive 'https://github.com/madler/zlib/archive/refs/tags/v1.3.1.zip' '.deps/zlib.zip' '50B24B47BF19E1F35D2A21FF36D2A366638CDF958219A66F30CE0861201760E6'
Get-CheckedArchive 'https://github.com/facebook/zstd/archive/refs/tags/v1.5.7.zip' '.deps/zstd.zip' '7897BC5D620580D9B7CD3539C44B59D78F3657D33663FE97A145E07B4EBD69A4'
$common = @('-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_POLICY_VERSION_MINIMUM=3.5', "-DCMAKE_INSTALL_PREFIX=$prefix")
cmake -S .deps/zlib-1.3.1 -B .deps/build-zlib @common -DZLIB_BUILD_EXAMPLES=OFF
cmake --build .deps/build-zlib --target install
cmake -S .deps/zstd-1.5.7/build/cmake -B .deps/build-zstd @common -DZSTD_BUILD_PROGRAMS=OFF -DZSTD_BUILD_SHARED=OFF -DZSTD_BUILD_STATIC=ON -DZSTD_BUILD_TESTS=OFF
cmake --build .deps/build-zstd --target install
```

### Mbed TLS 4.3.0

Use the fetch script included in the pinned NInfer tree. It checks the release digest. Leave the archive compressed.

使用固定版本的上游脚本下载并校验官方压缩包，无需解压。

```powershell
cmake "-DNINFER_MEDIA_SOURCES_DIR=$PWD/.deps/media" -DNINFER_MEDIA_SOURCES_ONLY=MBEDTLS -P .work/ninfer/cmake/FetchMediaSources.cmake
```

### FFmpeg 8.1

Obtain a Windows x64 LGPL shared development archive from [BtbN](https://github.com/BtbN/FFmpeg-Builds/releases). Select the 8.1 win64 LGPL shared variant with headers and import libraries. Extract its inner folder as `.deps/ffmpeg`. The reference archive reports `n8.1.4-43-gfc652537fd-20261220`, SHA-256 `D1AC69424AE610CC65F0CDCB2799B2208C14E15B3A52039FA9DF59862606705E`. Rolling downloads can change. Verify any replacement against its publisher's checksums. The script does not fetch or pin this package automatically.

选择带开发头文件和导入库的 win64 LGPL shared 版本，将压缩包内包含以下目录的那一层放在 `.deps/ffmpeg`。上方摘要只对应参考压缩包。滚动版本可能变化，请按发布方提供的校验值另行核实。

- `include/libavformat/avformat.h` and related headers
- `lib/avformat.lib`, `avcodec.lib`, `avutil.lib`, `swscale.lib`
- `bin/avformat-62.dll`, `avcodec-62.dll`, `avutil-60.dll`, `swscale-9.dll`, `swresample-6.dll`

## 4. Configure and build / 配置与编译

```powershell
.\build.ps1 -ConfigureOnly
.\build.ps1 -Jobs 3
```

The local build stages `bin/ninfer-serve.exe`, FFmpeg DLLs and `zlib.dll`. Lower `-Jobs` if host RAM runs short. The optional `-WithTests` builds `ninfer_tests` as well. It does not run tests. See [third-party terms](THIRD_PARTY_NOTICES.md) before sharing any outputs.

脚本将服务端、FFmpeg 和 zlib 的运行文件放到 `bin/`。内存紧张请调低 `-Jobs`。可选的 `-WithTests` 同时编译测试程序，需要另外运行。不要直接公开本机构建目录或缓存。

## 5. Check the model and launch / 校验模型与启动

Download the [reference model](https://huggingface.co/WaveCut/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-NInfer-all/tree/70a30cd0a4e0eedb0fee648f10e711406ca8325f) separately and place it in `models/`. The preview prints arguments without starting the server. Use the [README](README.md) for the full command.

单独下载上方链接的模型文件放入 `models/`。下列命令检查文件大小和摘要并预览启动参数，不占用显存。实际运行命令见[中文说明](README.zh-CN.md)。

```powershell
$model = Get-Item '.\models\Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer'
if ($model.Length -ne 16247476992 -or (Get-FileHash $model.FullName -Algorithm SHA256).Hash -ne '1c2cea0eead6504132977a87a3b590169eb43bc32b1cbdb8afe90854c75494f5') {
    throw 'Model size or SHA-256 mismatch'
}
.\serve.ps1 -MaxConcurrency 2 -AdaptiveDraft -RecallInterval 64 -VerifyShared -QueryProbe 16 -QueryCosine 700 -CpuQueryProbe -DryRun
```
