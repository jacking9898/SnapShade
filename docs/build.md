# SnapShade 构建与复现

以下命令在仓库根目录运行。构建机为 Apple Silicon Mac，安装 Xcode 和命令行工具。构建期需联网获取尚未缓存的依赖，版本与校验值见下载脚本。生成的工具链、权重、临时文件和输出都位于本目录。

首次配置本机固定签名时，在构建前运行一次 `./mac/setup-local-signing.sh`。脚本在用户登录钥匙串里创建或复用专用代码签名证书，私钥按不可导出方式导入。本地文件 `.mac-signing-identity` 只保存证书指纹，已排除在 Git 和安装包之外。请保留这张证书和私钥。后续直接运行 `./mac/build.sh`，脚本会核验签名并拒绝与已固定身份冲突的设置。在没有配置本机签名的工作区，可通过 `SNAPSHADE_SIGN_IDENTITY` 指定已有的 Apple 签名身份，否则使用临时签名。

只需生成独立压缩包时，运行 `./mac/build.sh --archive-only`，保留 `dist/mac/SnapShade.app` 原版本。常规构建后可用 `./mac/tests/local-signing.sh` 检查不同构建是否满足彼此的签名要求，并验证同名临时签名会被拒绝。此测试不修改运行中的应用，也不授予录屏权限。

```sh
./scripts/dependencies.sh
./scripts/icons.sh
./mac/build.sh
./windows/toolchain-macos.sh
./windows/nsis-macos.sh
./scripts/windows-package.sh
./windows/installer.sh
(cd dist && shasum -a 256 SnapShade-* > SHA256SUMS)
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

## 单独构建 Mac 精简版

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

精简版仅生成独立的 `-reduced.zip`，保留标准 ZIP 和 `dist/mac/SnapShade.app`。第一项对比逐位检查三个模型的原始浮点输出。第二项使用相同的合成图和识别代码，由 Ruby 脚本协调两个已预热的进程在每张图上轮流识别，每轮调换先后顺序，对比遮挡框数量、顺序和坐标。`build/runtime-compare/interleaved/` 下的 `timings.tsv` 记录单次识别耗时，包含临时缓冲区清理，排除抓屏、图片解码、绘制和导出。
