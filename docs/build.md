# SnapShade 构建与复现

以下命令在仓库根目录运行。构建机为 Apple Silicon Mac，安装 Xcode 和命令行工具。构建期需联网获取尚未缓存的依赖，版本与校验值见下载脚本。生成的工具链、权重、临时文件和输出都位于本目录。

首次配置本机固定签名时，在构建前运行一次 `./mac/setup-local-signing.sh`。脚本在用户登录钥匙串里创建或复用专用代码签名证书，私钥按不可导出方式导入。本地文件 `.mac-signing-identity` 只保存证书指纹，已排除在 Git 和安装包之外。请保留这张证书和私钥。后续直接运行 `./mac/build.sh`，脚本会核验签名并拒绝与已固定身份冲突的设置。在没有配置本机签名的工作区，可通过 `SNAPSHADE_SIGN_IDENTITY` 指定已有的 Apple 签名身份，否则使用临时签名。

## 本地构建和测试

本地开发可用 `./mac/build.sh` 构建带完整运行库的应用。加上 `--archive-only` 只生成测试用 ZIP，保留 `dist/mac/SnapShade.app` 原版本。常规构建后可用 `./mac/tests/local-signing.sh` 检查不同构建是否满足彼此的签名要求，并验证同名临时签名会被拒绝。此测试不修改运行中的应用，也不授予录屏权限。

```sh
./scripts/dependencies.sh
./scripts/icons.sh
./mac/build.sh
./windows/toolchain-macos.sh
./windows/nsis-macos.sh
./scripts/windows-package.sh
./windows/installer.sh
```

```sh
./scripts/test.sh 10
./mac/tests/tensors.sh
./mac/tests/latency.sh 32 --memory
./mac/tests/run.sh "$PWD/dist/Patterns-0.1.12.png" "$PWD/dist/Editor-0.1.12"
./mac/tests/latency.sh 10 150
./build/macui/latency 10 300
./dist/mac/SnapShade.app/Contents/MacOS/SnapShade --preview "$PWD/build/sample-2x.png" "$PWD/dist/Preview-0.1.12.png"
./dist/mac/SnapShade.app/Contents/MacOS/SnapShade --preview "$PWD/build/card-1.png" "$PWD/dist/Card-0.1.12-1.png"
```

离屏测试需要 macOS 窗口服务。`mac/tests/run.sh` 使用模拟的选屏回调检查直接截图、临时选屏、取消、异常和权限失效等流程，不触发真实桌面读取。上面的测试命令还会生成 `dist/Editor-0.1.12-window.png` 和 `dist/Editor-0.1.12-direct.png`，分别展示窗口高亮与选中后的编辑状态。

把最后一条命令中的 `--preview` 和两个路径改为 `--demo "$PWD/build/sample-2x.png"` 即可在合成图上交互试用。演示模式只支持自由框选，不会读取真实窗口列表。

## 离线中文姓名和地址

从 0.1.19 起，Mac 和 Windows 都使用 PaddleOCR + 百度 LAC。打包脚本会调用 `./scripts/prepare-lac.sh`，从[固定版本](../licenses/LAC-model.txt)获取模型和词典，逐一校验原件，再核对转换后的 FP16 权重。首次准备后可复用 `build/lac/source/` 中的原件。运行时只读取安装包内的 `model.fp16`、`word.dic`、`q2b.dic` 和 `tag.dic`，不需安装 Paddle Lite。Mac 构建使用 Xcode 的 pngcrush 和 Ruby 无损压缩图标，并逐个尺寸对比解码结果。

`./scripts/test.sh` 在原有规则测试之后运行 `./scripts/test-lac.sh`。完成下方的 Mac 精简版构建后，运行 `./scripts/compare-lac.sh` 对照测试当前版本。

脚本解压并校验签名。两个程序用同一份运行库、模型和模拟图，分别关闭和开启 LAC。每个页面预热一次后重复指定次数，结果写入脚本打印的 `build/lac-scenes.*/` 目录。[测试方法及局限](verification.md#lac)

## 录制功能

Mac 版使用系统 ScreenCaptureKit 采集选区，AVFoundation 和 Core Media 编码视频。Windows 版在导出 MP4 时加载系统 Media Foundation。两端共用 C++17 的逐帧识别、遮挡跟踪和 GIF 编码，不需要额外的模型或 FFmpeg。

0.1.18 将原生画面按 0.1.17 的尺寸规则生成识别副本。自动及手动遮挡映射回原生画面时向外取整。Mac 用系统 libcompression 的 LZ4 无损缓存打码帧，无法压小时保存该帧打码后的原始字节。Windows 使用 WIC PNG。录制选区最长边支持到 8192 像素，总像素数不超过 8192 × 4320。MP4 通常用 H.264，补边后超过 4096 像素长边或 4096 × 2304 总像素时尝试 HEVC。若系统不支持该编码器可改存 GIF。

在 Mac 上运行 `./mac/tests/recording.sh`，可用随包模型生成合成资料页的录制样本，验证两种格式的编码、解码和移动遮挡。需要可使用系统视频编码器的本机会话，输入不来自真实桌面。脚本会打印本次运行的 `build/recording.*` 目录。

## 构建 Mac 精简版

在 Apple Silicon Mac 上准备好标准依赖、Python 3.12、uv、CMake 和 Ninja。脚本用项目自带的 ONNX Runtime 1.24.4 将 PP-OCRv6 tiny 检测、识别和 YuNet 三个模型转换为 CPU 优化的 ORT 格式，根据优化后实际用到的算子和数据类型[裁剪运行库](https://onnxruntime.ai/docs/build/custom.html)。保留原精度、字典和识别规则。模型或目标架构变化后需要重新转换并构建匹配的库。Windows 和 Mac 常规构建继续使用原始 ONNX 文件。

```sh
./scripts/build-reduced-runtime.sh
full=vendor/ort/osx-arm64/libonnxruntime.dylib
slim=build/ort-trim/reduced/libonnxruntime.1.24.4.dylib
graphs=build/ort-trim/models
./scripts/runtime-outputs.sh "$full" "$slim" "$graphs"
./scripts/test.sh 1
SNAPSHADE_INTERLEAVE=1 ./scripts/runtime-compare.sh "$full" "$slim" 8 "$graphs"
./mac/build.sh --archive-only --runtime "$slim" --models "$graphs"
```

精简版仅生成独立的 `-reduced.zip`，保留本地测试包和 `dist/mac/SnapShade.app`。第一项对比逐位检查三个模型的原始浮点输出。第二项使用相同的合成图和识别代码，由 Ruby 脚本协调两个已预热的进程在每张图上轮流识别，每轮调换先后顺序，对比遮挡框数量、顺序和坐标。`build/runtime-compare/interleaved/` 下的 `timings.tsv` 记录单次识别耗时，包含临时缓冲区清理，排除抓屏、图片解码、绘制和导出。

## 发布到 GitHub Releases

Mac 只发布 Apple Silicon 精简版。构建好该版本及 Windows 安装版、免安装版后，在仓库根目录执行以下命令。

```sh
release_dir=$(./scripts/release-assets.sh) &&
  (cd "$release_dir" && shasum -a 256 -c SHA256SUMS && pwd)
```

脚本会核对平台版本和 Mac 精简模型，按固定文件名从 `dist/` 选出三个包，在独立目录生成 `SHA256SUMS`。校验通过后，**只上传打印目录里的四个文件**。带完整运行库的 Mac ZIP 留在本地供开发测试。
