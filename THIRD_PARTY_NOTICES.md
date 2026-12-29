# Licensing and third-party notices / 许可证与第三方声明

本仓库保留 [MIT](LICENSE)，适用范围为独立编写的启动脚本、构建脚本和文档。整个推理引擎不能统一标成 MIT。对上游源码的修改和新增的推理代码随[补丁](patches/muse-kvmem.patch)采用 Apache-2.0。每个变更文件均有修改标记，原有版权和许可声明继续有效。下表列出该构建涉及的主要组件和随附的许可文本。

本次只分发源码补丁、脚本、说明、版本锁与许可文件。模型、编译器、运行库和二进制文件由用户另行取得。若将来打包编译产物，请按实际文件重新核对静态链接库、DLL 和传递依赖，尤其是 FFmpeg 对应源码和 NVIDIA 再分发条款。此清单不构成对任何二进制包的许可确认。

## What this repository distributes

The [MIT license](LICENSE) covers the original standalone scripts and documentation. The [integration patch](patches/muse-kvmem.patch), including the new implementation files, is provided under [Apache-2.0](licenses/NInfer-ALL.txt). It contains NInfer-all source excerpts. The first line of each patched file identifies the change. Preserve the original attributions and relevant notices. Follow [section 4 of Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) when redistributing source or object form. No endorsement or trademark rights are implied.

The build checks out two separate repositories pinned in [upstream.lock.json](upstream.lock.json). No root NOTICE file was present at either pinned revision. Keep applicable nested notices, including those below.

| Component and revision | Use | Terms |
| --- | --- | --- |
| [NInfer-all 2026-12-26.1](https://github.com/iamwavecut/ninfer-all/tree/4c2beb3ad1457c7861f33b0a495f0ad01791f678) | Inference engine, modified by this patch | [Apache-2.0](licenses/NInfer-ALL.txt) |
| [KVMem 0.20.0](https://github.com/kvmem/kvmem/tree/9fa00584fc4b5a88975777907935e9252baefabf) | Host KV store, memory contract and spill I/O, without the KVMem UI or server | [Apache-2.0](licenses/KVMem.txt) |
| KVMem-vLLM in that KVMem tree | Repository and garbage collection sources | [Apache-2.0](licenses/KVMem-vLLM.txt) |

## Dependency inventory for local builds

The following materials come from the pinned source trees or separately supplied development packages. Their terms remain independent. The license texts in [licenses/](licenses/) are retained for reference. Inclusion in this inventory does not mean every component is linked in every build.

| Component | License and attribution |
| --- | --- |
| cpp-httplib, nlohmann/json | [MIT](licenses/cpp-httplib-LICENSE.txt), [MIT](licenses/nlohmann-LICENSE.MIT.txt) |
| ggml quantization code, llama-jinja | [MIT](licenses/ggml-quants-LICENSE.txt), [MIT](licenses/llama-jinja-LICENSE.txt) and [Unicode](licenses/llama-jinja-UNICODE-LICENSE.txt) |
| spdlog and fmt | [MIT](licenses/spdlog-LICENSE.txt), [MIT](licenses/fmt-LICENSE.txt) |
| utf8proc and data | [MIT and Unicode data notices](licenses/utf8proc-LICENSE.md.txt) |
| XGrammar, DLPack, picojson | [Apache-2.0](licenses/xgrammar-LICENSE.txt) and [NOTICE](licenses/xgrammar-NOTICE.txt), [Apache-2.0](licenses/dlpack-LICENSE.txt), [BSD-2-Clause](licenses/picojson.txt) |
| OrbitQuant STQ and sushi | [Apache-2.0](licenses/orbitquant_stq-LICENSE.txt) and [NOTICE including MIT attribution](licenses/orbitquant_stq-NOTICE.txt) |
| Mbed TLS 4.3.0 and bundled TF-PSA-Crypto | Apache-2.0 option under the dual licenses for [Mbed TLS](licenses/Mbed-TLS.txt) and [TF-PSA-Crypto](licenses/TF-PSA-Crypto.txt) |
| zlib 1.3.1, Zstandard 1.5.7 | [zlib](licenses/zlib.txt), [BSD-3-Clause option](licenses/zstd.txt) |
| FFmpeg shared libraries | [LGPLv3 text from the reference build](licenses/FFmpeg-LGPLv3.txt). Check the actual build flags and additional components. |

## Before distributing binaries

- The local build copies five shared FFmpeg libraries and zlib into `bin/` for use on the builder's computer. The reference BtbN FFmpeg build enables version 3 and shared libraries. For redistribution, follow the [FFmpeg checklist](https://ffmpeg.org/legal.html) and [LGPLv3](https://www.gnu.org/licenses/lgpl-3.0.html). Retain the applicable GPL and LGPL texts, attribution, replaceability and debugging rights. Arrange compliant access to the exact corresponding source, build configuration, scripts and changes. Review all enabled libraries and codecs. A link to an unrelated latest build cannot establish compliance.
- Check the [CUDA Toolkit EULA](https://docs.nvidia.com/cuda/eula/index.html) for the version used, including its redistribution attachment. Consider both static CUDA runtime code and dynamic cuBLAS libraries. Check [Microsoft runtime distribution terms](https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files) separately. No SDK, driver, runtime DLL or compiler is included here.
- Check the exact [WaveCut model revision](https://huggingface.co/WaveCut/Muse-Glimmer-1.5-30B-GSQ-RCO-IQ3_XXS-NInfer-all/tree/70a30cd0a4e0eedb0fee648f10e711406ca8325f), its base model and the embedded vision and draft components separately before sharing weights. Repository licensing does not grant rights to those files.
- Recheck the actual release file list, versioned notices and paths embedded in compiled artifacts on every rebuild. Keep build directories, user configuration and KV spill data private.
