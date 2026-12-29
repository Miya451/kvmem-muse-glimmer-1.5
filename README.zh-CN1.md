# KVMem for Muse Glimmer 1.5

英文版：[README.md](README.md)

NInfer-all 已支持 Muse。本项目把 KVMem 主存存储接入 Muse Glimmer 1.5 30B 的全局注意力路径，并在 Windows 上使用 RTX 5070 Ti 16 GB 与 32 GB 系统内存运行，逻辑上下文上限为 1,048,576 个 token。项目保留全局 NoPE、INT8 分页 KV、DFlash2 推测解码、视觉 overlay、前缀复用、词法与 Query 刷新，以及随活动请求数缩放的动态窗口。

这是源码发布，不包含二进制、模型权重或 DLL。先构建服务，再在本机启动。

## 受众与硬件

实测目标是 Windows 50 系列 16 GB 显存显卡，具体为 RTX 5070 Ti 16 GB 和 32 GB 系统内存。其他 GPU 未验证。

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
git clone https://github.com/Miya451/kvmem-muse-glimmer-1.5.git
cd kvmem-muse-glimmer-1.5
.\build.ps1 -PrepareOnly
```

## KVMem 对长任务的意义

KVMem 让开头历史常驻，并把动态页面增量搬运进物理窗口，直接读取分页 INT8 KV，而不必重算全部历史。DFlash2 在同一条序列的一次验证批次内共享候选 token 的召回选择。不同请求之间不共享召回页。

## 启动

以两个并发请求启动：

```powershell
.\serve.ps1 -MaxConcurrency 2 -AdaptiveDraft -PrefillChunk 512 -RecallInterval 64 -VerifyShared -QueryProbe 16 -QueryCosine 700 -CpuQueryProbe
```

单个并发请求使用 `-MaxConcurrency 1`。多余请求排队。

默认权重路径为 `models/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer`。可使用 `-Model` 指定其他路径。

默认权重下载地址：[Hugging Face](https://huggingface.co/WaveCut/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-NInfer-all/blob/70a30cd0a4e0eedb0fee648f10e711406ca8325f/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-ninferall-v4.ninfer)。

服务默认提供 OpenAI 兼容本机 API `http://127.0.0.1:8080/v1`，无鉴权。可这样探测：

```powershell
Invoke-RestMethod http://127.0.0.1:8080/v1/models
```

## 窗口缩放

逻辑上下文上限为 1,048,576 个 token。这个上限不是对全部历史做完整注意力。注意力使用下表中的物理窗口，并包含开头、最近和召回页。

| 活动请求数 | 历史窗口 | 开头保留 | 最近保留 | 预留 |
| --- | ---: | ---: | ---: | ---: |
| 1 | 128,000 | 16,384 | 32,768 | 8,192 |
| 2 | 每路 64,000 | 每路 8,192 | 每路 16,384 | 每路 8,192 |

表中历史值是预算上限。单个活动请求按需扩窗。预留固定为 8,192 并循环复用，输出长度可以超过 8,192 个 token，但预留本身并不增长。推理槽按活动请求数计算。四个前缀会话是缓存的前缀，不是推理槽。

KVMem 磁盘缓存按需创建于 `cache/`。实测配置使用 12.5 GiB 临时磁盘容量。

## 实测条件与限制

测量使用 IQ3_XXS、INT8 KV、主存词表、自适应 DFlash2 上限 7 个草稿 token、视觉 overlay 3,072、温度 0、xhigh 推理强度和预填块 512。首次输入分别为 77,687 和 79,463 个 token。两份合成报告各在中段给出一个编号。六次长请求都返回了正确编号。峰值采样显存为 15,815 MiB。

这些测试不代表真实长任务召回率，没有填满 1M 上下文，也没有测试两个请求同时上传图片。结果来自单次运行，应理解为实测示例，而非保证。

## 许可证

MIT 许可证适用于本项目自有独立脚本文档。补丁为 Apache-2.0。第三方声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。上游详情见 [upstream.lock.json](upstream.lock.json)。
