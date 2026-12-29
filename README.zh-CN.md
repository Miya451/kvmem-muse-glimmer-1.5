# KVMem for Muse Glimmer 1.5

English：[README.md](README.md)

NInfer-all 已支持 Muse。本项目把 KVMem 主存存储接入 Muse Glimmer 1.5 30B 的全局注意力路径，并在 Windows 上使用 RTX 5070 Ti 16 GB 与 32 GB 系统内存运行，逻辑上下文上限为 1,048,576 个 token。项目保留全局 NoPE、INT8 分页 KV、DFlash2 推测解码、视觉 overlay、前缀复用、词法与 Query 刷新，以及随活动请求数缩放的动态窗口。

这是源码发布，不包含二进制、模型权重或 DLL。先构建服务，再在本机启动。

## 已测试硬件

RTX 5070 Ti 16 GB + DDR4 32 GB 系统内存。其他 GPU 未验证。

## 要求

- PowerShell 7 和 Windows x64
- MSVC 开发环境
- Ninja、CMake、Python 和 CUDA 13.3，支持 SM120a

依赖详情见 [BUILD.md](BUILD.md)。

## 构建顺序

1. 用 Git 克隆仓库，或解压下载的 ZIP 并跳过 clone 和目录切换步骤。
2. 运行 `.\build.ps1 -PrepareOnly`。这一步只准备源码。
3. 遵照 [BUILD.md](BUILD.md) 安装所需依赖。
4. 运行 `.\build.ps1` 构建服务。

```powershell
git clone https://github.com
cd kvmem-muse-glimmer-1.5
.\build.ps1 -PrepareOnly
```

## KVMem 对长任务的意义

KVMem 让开头历史常驻，并把动态页面增量搬运进物理窗口，直接读取分页 INT8 KV，而不必重算全部历史。DFlash2 在同一条序列的一次验证批次内共享候选 token 的召回选择。不同请求之间不共享召回页。

## 快速启动

PowerShell 使用：

```powershell
.\serve.ps1 -MaxConcurrency 1 -AdaptiveDraft -PrefillChunk 512 -RecallInterval 64 -VerifyShared -QueryProbe 16 -QueryCosine 700 -CpuQueryProbe
```

另外支持以两个推理槽启动（要求多任务并行处理且追求速度的时候启用，注意开启后默认单路的历史窗口减为总窗口的一半）：

两个推理槽使用 `-MaxConcurrency 2`。

默认模型路径为 `models/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer`。可使用 `-Model` 指定其他路径。

默认模型下载地址：[Hugging Face](https://huggingface.co)。

服务默认提供 OpenAI 兼容本机 API `http://127.0.0.1:8080/v1`，无鉴权。可这样探测：

```powershell
Invoke-RestMethod http://127.0.0.1:8080/v1/models

```

## 窗口缩放

逻辑上下文上限为 1,048,576 个 token。这个上限不是对全部历史做完整注意力。注意力默认使用下表中的物理窗口，并包含开头、最近和召回页。

| 活动请求数 | 历史窗口 | 开头保留 | 最近保留 | 生成预留 | 备注 |
| --- | ---: | ---: | ---: | ---: | --- |
| 1 | 128,000 | 16,384 | 32,768 | 8,192 | — |
| 2 | 每路 64,000 | 每路 8,192 | 每路 16,384 | 每路 8,192 | 单推理槽时可忽略 |

表中历史值是预算上限。单个活动请求按需扩窗。生成预留固定为 8,192 个 token 并循环复用，输出长度可以超过 8,192 个 token，但生成预留本身并不增长。推理槽按活动请求数计算。四个前缀会话是缓存的前缀，不是推理槽。

KVMem 磁盘缓存按需创建于 `cache/`。实测配置使用 12.5 GiB 临时磁盘容量。

## 实测条件

### 2026-12-29 Windows 便携版回归

在 Windows x64、RTX 5070 Ti 16 GB、32 GB DDR4 和 NVIDIA 621.47 驱动上，使用 `Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer`。便携版启用双槽、INT8 KV、主存词表、自适应 DFlash2（最多 7 个草稿 token）和视觉 overlay（上限 1,024）。预填块为 512，温度为 0，推理强度为 `xhigh`。

**百万上下文首轮解码 64.1 token/s，追问解码 76.0 token/s。** 测试时只有一个活动请求，历史窗口扩至 128,000。冷启动需要处理全部输入，追问只需预填 39 个新 token。

| 指标 | 首轮 | 追问 |
| --- | ---: | ---: |
| 输入 token | 1,046,528 | 1,046,565 |
| 复用前缀 token | 0 | 1,046,526 |
| 首个输出耗时 | 约 14 分 38 秒 | 286 毫秒 |
| 输出 token（含思考） | 452 | 305 |
| DFlash2 接受数 / 提案数 | 325 / 528 | 237 / 310 |
| 客户端总耗时 | 885.09 秒 | 4.36 秒 |

首轮预填充约 1,192 token/s。合成运输日志包含 4,184 个干扰项，三个目标分别位于约 14.2 万、61.5 万和 80.7 万 token 处。首轮按指定顺序答对全部编号。追问的对话历史包含首轮答案，模型正确逆序复述，主要验证了前缀复用和指令遵循。每秒采样一次，系统最低可用物理内存为 11,253 MiB。KVMem 磁盘读写错误为 0。

### 其他场景

| 场景 | 解码速度（token/s） | 结果 |
| --- | ---: | --- |
| 算术 / 中文自述 | 138.5 / 102.2 | 17 × 19 答对，中文连贯 |
| PNG / JPEG | 135.9 / 133.3 | 两次均正确识别标题、数量和相对位置 |
| 单路 130,938 token | 88.4 | 三个编号顺序正确，预填充约 1,551 token/s |
| 双路首次请求，每路 77,684 token | 52.9 / 90.9 | 同时提交，分别答对各自编号 |
| 双路追问，每路 77,709 token | 65.3 / 69.0 | 各复用 77,682 token，首个输出分别耗时 280 / 224 毫秒 |
| 单槽关闭视觉和 DFlash2 | 57.1 | 同一算术题仍答对，多个设置同时变化 |

以上是单次测量，解码速度包含思考 token，不含预填充时间。双路数据为各请求的速度。实际表现随任务、缓存命中和桌面显存占用而变化。双槽搭配 3,072 视觉预算曾因显存不足启动失败，本轮使用 1,024。

## 许可证

MIT 许可证适用于本项目自有独立脚本文档。补丁为 Apache-2.0。第三方声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。上游详情见 [upstream.lock.json](upstream.lock.json)。
