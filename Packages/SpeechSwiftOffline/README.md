# speech-swift 的离线源码

本包选取 [soniqo/speech-swift](https://github.com/soniqo/speech-swift) 固定提交 `acc12681e84cbeab885130fab740a8e3db95a5f1` 的 Qwen3-ASR 和 Silero VAD 推理源码。Apache-2.0 原文随 `AudioCommon` 资源复制到应用包。MLX 继续使用 `mlx-swift` 0.31.6。

`Qwen3ASRModel.fromLocalModel(modelId:directory:progressHandler:)` 和 `SileroVADModel.fromLocalModel(directory:engine:)` 要求本地文件 URL。Qwen 加载时按索引核对权重分片，保留上游的模型大小、量化选择、分片加载和 MLX 内存预算。上游下载器、Hub 及服务端依赖未纳入本包。改过的上游文件开头有 Cyano 修改说明。

应用和包均可直接用 `xcodebuild`。维护时使用下列命令从已有的上游 Git 仓库比对固定提交、文件清单、补丁和许可证。加 `--write` 会用同一来源更新本地源码。

```sh
Tools/offline/sync-speech-swift.sh /path/to/speech-swift
```

应用的 Release 配置启用链接器死代码裁剪，移除 MLX 未引用的分布式套接字实现。发布时对最终应用包执行以下检查。

```sh
Tools/offline/audit-release.sh "/path/to/Cyano Voice Typing.app"
```
