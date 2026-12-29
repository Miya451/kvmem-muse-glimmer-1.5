# KVMem for Muse Glimmer 1.5

中文: [README.zh-CN.md](README.zh-CN.md)

NInfer-all already supports Muse. This project adds KVMem host-memory storage to the global attention path of Muse Glimmer 1.5 30B, and runs it on Windows with an RTX 5070 Ti 16 GB and 32 GB system RAM at a logical context limit of 1,048,576 tokens. It keeps global NoPE, INT8 paged KV, DFlash2 speculative decoding, vision overlay, prefix reuse, lexical and query refresh, and dynamic windows that scale with the number of active requests.

This is a source release. It does not include binaries, model weights, or DLLs. Build the server first, then start it locally.

## Tested hardware

RTX 5070 Ti 16 GB + DDR4 32 GB system RAM. Other GPUs are not verified.

## Requirements

- PowerShell 7 and Windows x64
- MSVC development environment
- Ninja, CMake, Python, and CUDA 13.3 with SM120a support

Dependency details are in [BUILD.md](BUILD.md).

## Build order

1. Clone the repository with Git, or unzip the downloaded ZIP and skip the clone and directory change steps.
2. Run `.\build.ps1 -PrepareOnly`. This step only prepares source material.
3. Follow [BUILD.md](BUILD.md) to install the required dependencies.
4. Run `.\build.ps1` to build the server.

```powershell
git clone https://github.com
cd kvmem-muse-glimmer-1.5
.\build.ps1 -PrepareOnly
```

## How KVMem helps long tasks

KVMem keeps the opening history resident and moves dynamic pages incrementally into the physical window, reading paged INT8 KV directly instead of recomputing the whole history. DFlash2 shares the recall choice within a single verification batch of candidate tokens for one sequence. Different requests do not share recalled pages.

## Quick start

Run in PowerShell:

```powershell
.\serve.ps1 -MaxConcurrency 1 -AdaptiveDraft -PrefillChunk 512 -RecallInterval 64 -VerifyShared -QueryProbe 16 -QueryCosine 700 -CpuQueryProbe
```

Starting with two inference slots is also supported (enable this for parallel multi-tasking and higher throughput; note that the default history window per slot is halved to half of the total window).

Use `-MaxConcurrency 2` for two inference slots.

The default model path is `models/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer`. Use `-Model` to specify another path.

Download the default weight from [Hugging Face](https://huggingface.co).

The server exposes an OpenAI-compatible local API at `http://127.0.0`, without authentication by default. Probe it with:

```powershell
Invoke-RestMethod http://127.0.0
```

## Window scaling

The logical context limit is 1,048,576 tokens. That limit is not full attention over the whole history. Attention uses the physical window below by default, with sink, recent, and recalled pages.

| Active requests | History window | Sink | Recent | Reserve | Notes |
| --- | ---: | ---: | ---: | ---: | --- |
| 1 | 128,000 | 16,384 | 32,768 | 8,192 | — |
| 2 | 64,000 each | 8,192 each | 16,384 each | 8,192 each | Ignored in single-slot mode |

The history values are budget caps. A single active request expands the window on demand. The reserve is fixed at 8,192 tokens and is reused cyclically, so generated output can exceed 8,192 tokens while the reserve itself does not grow. Inference slots count active requests. The four prefix sessions are cached prefixes, not inference slots.

The KVMem disk cache is created under `cache/` when needed. The tested configuration uses 12.5 GiB of temporary disk capacity.

## Tested conditions

Measurements used the `Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer` quantized model, INT8 KV quantization, host-memory vocabulary, adaptive DFlash2 (up to 7 draft tokens), vision budget 3,072, `xhigh` reasoning effort, and prefill chunks of 512. Combined decoding speed across 4 turns at 1M context reached 68.14 tokens/s.

## License

The MIT license applies to this project's own independent scripts and documentation. Patches are Apache-2.0. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party notices. Upstream details are in [upstream.lock.json](upstream.lock.json).
