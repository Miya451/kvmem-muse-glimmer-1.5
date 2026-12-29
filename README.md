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

The server exposes an OpenAI-compatible local API at `http://127.0.0.1:8080/v1`, without authentication by default. Probe it with:

```powershell
Invoke-RestMethod http://127.0.0.1:8080/v1/models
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

### Windows portable build tested on 2026-12-29

We ran `Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer` on Windows x64 with an RTX 5070 Ti 16 GB, 32 GB of DDR4 RAM and NVIDIA driver 621.47. The portable build used two slots, INT8 KV, host-resident embeddings, adaptive DFlash2 (up to 7 draft tokens) and vision overlay with a limit of 1,024 merged tokens. We used 512-token prefill chunks, temperature 0 and `xhigh` reasoning effort.

**At 1M context, the first turn decoded at 64.1 tokens/s and the follow-up at 76.0 tokens/s.** One request was active, so the history window expanded to 128,000 tokens. The first turn processed the entire prompt. The follow-up needed only 39 new prefill tokens.

| Metric | First turn | Follow-up |
| --- | ---: | ---: |
| Input tokens | 1,046,528 | 1,046,565 |
| Reused prefix tokens | 0 | 1,046,526 |
| Time to first token | About 14 min 38 s | 286 ms |
| Output tokens including reasoning | 452 | 305 |
| DFlash2 tokens accepted / proposed | 325 / 528 | 237 / 310 |
| End-to-end client time | 885.09 s | 4.36 s |

Cold prefill averaged about 1,192 tokens/s. A synthetic shipping log contained 4,184 distractors and three target IDs near tokens 142,000, 615,000 and 807,000. The first turn returned all three IDs in the requested order. The follow-up included the first answer in its history and correctly reversed the order, testing prefix reuse and instruction following. Available system RAM reached a minimum of 11,253 MiB in one-second samples. KVMem reported zero disk I/O errors.

### Other workloads

| Workload | Decode speed (tokens/s) | Result |
| --- | ---: | --- |
| Arithmetic / Chinese self-introduction | 138.5 / 102.2 | Correct product of 17 × 19 and fluent Chinese |
| PNG / JPEG | 135.9 / 133.3 | Correct title, count and relative position for both images |
| One request, 130,938 tokens | 88.4 | All three IDs in order, prefill about 1,551 tokens/s |
| Concurrent first turns, 77,684 tokens each | 52.9 / 90.9 | Submitted together, each returned its own ID |
| Concurrent follow-ups, 77,709 tokens each | 65.3 / 69.0 | Each reused 77,682 tokens, first token in 280 / 224 ms respectively |
| One slot with vision and DFlash2 disabled | 57.1 | Same correct arithmetic answer with several settings changed |

These are single-run measurements. Decode rates include reasoning tokens and exclude prefill time. Concurrent rates are per request. Performance varies with the workload, prefix reuse and VRAM used by other applications. A two-slot startup with a vision limit of 3,072 failed due to insufficient free VRAM, so this run used 1,024.


## License

The MIT license applies to this project's own independent scripts and documentation. Patches are Apache-2.0. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for third-party notices. Upstream details are in [upstream.lock.json](upstream.lock.json).
