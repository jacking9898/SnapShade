<p align="center">
  <img src="docs/images/snapshade.png" width="92" alt="SnapShade 的薄荷绿小黑猫图标">
</p>

<h1 align="center">SnapShade</h1>

<p align="center">
  <strong>简体中文</strong> &nbsp;·&nbsp; <a href="README.en.md">English</a>
</p>

<p align="center">
  <strong>截图、录屏，让小黑猫跟着敏感信息移动。</strong><br>
  支持 macOS 和 Windows，识别模型随应用安装，离线可用。
</p>

<p align="center">
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-mac-arm64-reduced.zip"><strong>Mac 精简版</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-mac-arm64.zip">Mac 标准版</a> &nbsp;·&nbsp;
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-win-x64-setup.exe"><strong>Windows 安装版</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-win-x64.zip">Windows 免安装版</a>
</p>

<p align="center">
  <sub><a href="https://github.com/jacking9898/SnapShade/releases/tag/v0.1.19">v0.1.19</a> &nbsp;·&nbsp; <a href="#中文姓名和地址">中文姓名和地址</a> &nbsp;·&nbsp; 原生分辨率 MP4 &nbsp;·&nbsp; 三档 GIF &nbsp;·&nbsp; <a href="#检查更新">检查更新</a></sub>
</p>

<p align="center">
  <img src="docs/images/recording-redaction.gif" width="800" alt="模拟资料卡向右下方移动，手机号上的小黑猫跟随移动。邮箱出现后，第二处遮挡自动出现。">
  <br>
  <sub>这段 4 秒的 GIF 由 SnapShade 0.1.18 处理模拟资料页并导出。留意第二行，邮箱出现时，小黑猫也跟着出现。</sub>
</p>

## 中文姓名和地址

分享一张成员名单时，别忘了邮箱旁边的名字。**v0.1.19** 在 Mac 和 Windows 上都加入了百度 LAC。即使每行没有写「姓名」，小黑猫也能尝试遮住人名，还会查找含街道和门牌号的中文地址。模型随包安装，离线运行，无需设置。

| v0.1.18 · 遮住 3 个邮箱 | v0.1.19 · 再遮住 3 个姓名 |
| :---: | :---: |
| ![旧版在模拟成员名单中遮住邮箱，左栏姓名仍可见](docs/images/members-018.png) | ![新版同时遮住三位成员的姓名和邮箱，右栏状态仍可见](docs/images/members-019.png) |

两图来自同一张模拟名单的 Mac 自动识别预览，没有手动补遮。LAC 只分析 PaddleOCR 读出的文字，模糊小字、换行地址和聊天中的人名仍可能漏遮。**分享前请核对，漏掉的地方直接拖动补遮。** [查看 16 个场景的对照结果](docs/verification.md#lac)

## 录制 MP4 和 GIF

1. **选好范围**　按 <kbd>Option</kbd> + <kbd>A</kbd>（Mac）或 <kbd>Alt</kbd> + <kbd>A</kbd>（Windows），单击窗口或拖出选区。等识别完成，可以先拖动补遮，再点工具栏的**摄像机**。Mac 需要开启「直接截图权限」。
2. **开始录制**　点「开始录制」，回到原应用操作。录制范围固定在屏幕上，最长 60 秒，不录声音和截图标注。点「结束」（Mac）或「完成」（Windows），也可以再按一次截图快捷键停止。取消会回到原截图。
3. **检查并保存**　Mac 可拖动进度条检查遮挡，在预览下方选 GIF 尺寸，或直接保存 MP4。Windows 在保存对话框中选择文件类型，选 GIF 后再选择尺寸。

| 想分享的内容 | 建议格式 | 输出尺寸 |
| --- | --- | --- |
| 代码、网页、小字较多的操作演示 | MP4 | 保留选区原始像素，奇数边补 1 像素 |
| 聊天、文档里的循环演示 | GIF | 长边默认 **1440 px**，可选 960 或 1920 px，小选区不放大 |

小黑会跟踪自动遮挡和手动补遮。每个录入的画面都会重新识别，截图中删除的自动遮挡也可能重新出现。帧率上限为每秒 10 帧，识别耗时较长时会降低帧率。

> [!IMPORTANT]
> 快速滚动、缩放和切换页面都可能漏遮。分享前请检查整段录制。Mac 的预览会缩放以适应窗口，右侧显示 MP4 实际输出尺寸。

## 选窗口，还是只截一块？

![macOS 编辑器中的个人资料页。四行文字上趴着小黑猫，右侧二维码被一只坐着的猫遮住，工具栏显示自动遮挡 5 处。](docs/images/contact-editor.png)

<p align="center">
  <sub>这张模拟资料页中，姓名、手机号、邮箱、地址和二维码由 macOS 版自动遮挡。</sub>
</p>

按 <kbd>Option</kbd> + <kbd>A</kbd>（Mac）或 <kbd>Alt</kbd> + <kbd>A</kbd>（Windows）开始截图。**单击和拖动都能直接用，无需切换模式。**

- **截整个窗口**　把鼠标移到目标窗口，绿色边框会标出范围，顶部显示截图尺寸。单击即可选中。
- **截 Mac 顶部菜单栏**　菜单栏可见时，把鼠标移到 、应用菜单或时钟上，绿色边框会标出整条菜单栏。单击选中，也可以拖动只框其中一段。
- **只截一部分**　即使窗口已高亮，也可以直接按住鼠标拖出想要的区域。选好后可以拖动外框微调，按 <kbd>R</kbd> 重新选择。

| 悬停预览 | 选中编辑 |
| :---: | :---: |
| ![模拟订单窗口高亮，提示单击选窗口或拖动框选，尺寸为 1224 × 588](docs/images/window-hover.png) | ![单击选中窗口后出现调整手柄和工具栏，地址已手动补遮](docs/images/order-editor.png) |

窗口重叠时，优先选中鼠标下最上层的窗口。截图保留屏幕上实际可见的内容。想截完整窗口，请先把它移到最前面，并放在同一块屏幕内。

## 标注和贴图

![模拟订单中的小黑猫打码、红框和箭头标注。鼠标停在工具栏上时显示「滚动截图」。](docs/images/capture-tools.png)

把鼠标停在工具图标上，就能看到工具名。

选好范围后，默认用小黑猫打码。点工具栏的**矩形、椭圆、箭头、画笔**，在选区内拖动即可画出红色标注。箭头指向松开鼠标的位置。选**文字**后单击输入，按回车确认，Esc 放弃当前文字。点撤销可以逐笔退回。

点**图钉**或按 **⌘ P / Ctrl + P**，截图会在原位置置顶。拖动贴图可以移位，双击或右键关闭。可以同时保留多张贴图。贴图、复制和 PNG 都会合并标注与打码，识别完成后才能输出。

切回**小黑猫**可以继续补遮、移动或缩放遮挡。红色标注用于提示重点，敏感内容请用小黑猫遮挡。

## 滚动截图和提取文字

**截长图**　框住网页或文档中真正滚动的部分，尽量避开浏览器工具栏和固定侧栏。选好后先点工具栏的「滚动截图」（上下箭头）。等整排工具栏收起、出现「取消 / 完成」浮条，把鼠标移回原页面正文，用滚轮向下滚动或用触控板双指向上滑。浮条显示拼接高度。Mac 上如果画面失去重叠，「完成」会暂时变灰。回到上一段正文，等高度恢复后继续向下滚动。如果提示「抓取中断」，点「完成」可以保留已经拼接的部分。滚到想要的结尾，点「完成」回到编辑器，核对接缝与自动遮挡，再补遮、标注或导出。点「取消」回到最初的截图。

- 请在手工打码、移除遮挡或添加标注之前启动滚动截图。Mac 滚动截图需要「直接截图权限」，系统的一次性选屏可用于普通截图。
- 长图最多 32,768 像素高、约 3,355 万像素，先到的限制生效。预览适配屏幕，保存和复制保留原始像素。纯色、重复图案、视频和滚动过快都可能影响拼接。

**提取文字**　等识别完成，点文字扫描图标或按 ⌘ T / Ctrl + T。应用按阅读顺序预览文字，确认复制时才更新剪贴板。只提取完整落在选区内且与当前遮挡框没有交集的文字块。哪怕只遮住一个字，也会跳过这一整块。手动补遮、移开遮挡或撤销后，再次提取会按当前画面重新过滤。红色标注不参与打码，也不会加入原图的识别文字。

## 打码前后

分享订单时，可以保留字段名，只遮住收件信息。在这张模拟订单里，姓名和电话已经遮好，再用鼠标框住地址就能导出右图。

| 原始截图 | 导出效果 |
| :---: | :---: |
| ![模拟订单中显示示例用户、全零电话号码和虚构地址](docs/images/order-before.png) | ![收件人、联系电话和收件地址都已被小黑猫遮住，导出图中没有编辑工具栏](docs/images/order-after.png) |

遮挡框内先铺满不透明的薄荷绿底色，再画上小黑猫。复制或保存时，遮挡和截图合并成一张图片，接收方无法移开小黑猫查看被覆盖的原文。

<details>
<summary><strong>看看编辑时怎么补遮、移动和缩放</strong></summary>

- **补遮**　在截图选区内的空白处直接拖出一个框。
- **移动和缩放**　拖小黑猫的身体移动，拖四角调整大小。
- **删除和撤销**　右键点小黑猫删除该处遮挡。点撤销按钮可以恢复。
- **调整截图范围**　拖外框的边或角改变范围，拖上方尺寸标签整体移动选区。

这个操作示例在 macOS 测试画布上预设了两个遮挡框，再模拟拖动补遮地址。对比图由编辑器实际导出。

</details>

### 小黑猫会跟着框变换姿势

方框里坐着，长条里趴着，竖着的文字也能沿长边遮挡。遇到特别长的地址，最多会有四只猫并排趴下。

![实际导出的遮挡样式，从左到右依次为坐姿、横向趴姿、长条双猫和竖向趴姿](docs/images/cat-poses.png)

## 开始使用

- **macOS 14 及以上（Apple Silicon）**　推荐精简版。两版功能相同，精简版只保留模型需要的运行库组件。解压后打开 `SnapShade.app`。按 <kbd>Option</kbd> + <kbd>A</kbd> 截图，也可以点菜单栏的小黑猫。
- **Windows 10 / 11（x64）**　运行安装程序，或完整解压后打开 `SnapShade.exe`。按 <kbd>Alt</kbd> + <kbd>A</kbd> 截图。

1. **选择范围**　单击高亮窗口或拖动框选。没有可选窗口时仍可自由框选。
2. **检查**　等识别完成，逐项核对。漏掉的内容直接拖动补遮，多遮的地方右键删除。
3. **分享**　按 <kbd>Enter</kbd> 复制，或点工具栏的保存按钮导出 PNG。

> [!IMPORTANT]
> 小字、反光、倾斜证件和换行地址都可能漏识别。**请等识别完成并核对后再复制或保存。** 如果提前点了复制或保存，识别完成后就会自动执行。

[版本说明 v0.1.19](https://github.com/jacking9898/SnapShade/releases/tag/v0.1.19) · [SHA-256 校验值](https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SHA256SUMS) · [全部版本](https://github.com/jacking9898/SnapShade/releases)

Mac 版使用自签名证书，未经 Apple 公证。Windows 版和安装器未签名，尚未在 Windows 实机验证。系统可能提示未知发布者。

### 检查更新

点 Mac 菜单栏的小黑猫，或右键单击 Windows 托盘图标，选择 **检查更新**。如果菜单里还没有这一项，请先从上方下载对应版本，退出旧版后再安装。

只有主动检查时，更新器才会连接 GitHub Releases。发现更新的正式版后，它会自动下载对应平台的安装包，核对文件大小和 SHA-256。截图和识别内容不会发送给 GitHub。截图期间会推迟更新提示。

- **Mac** 还会核对应用签名。点 **安装并重新启动** 即可更新。当前位置不可写时，可以另存 ZIP 后手动安装。
- **Windows 安装版** 确认后打开安装向导，完成时可以直接重启 SnapShade。
- **Windows 免安装版** 下载完成后会定位到 ZIP。退出旧版并完整解压，再启动新目录中的 `SnapShade.exe`。

<details>
<summary><strong>完整快捷键</strong></summary>

| 操作 | macOS | Windows |
| --- | --- | --- |
| 框选整个屏幕 | ⌘ A | Ctrl + A |
| 删除遮挡 | 右键或 Control + 点击 | 右键点击 |
| 撤销 | ⌘ Z | Ctrl + Z |
| 重新框选 | R | R |
| 移动工具栏 | Tab | Tab |
| 复制 | Enter 或 ⌘ C | Enter 或 Ctrl + C |
| 保存 PNG | ⌘ S | Ctrl + S |
| 提取文字 | ⌘ T | Ctrl + T |
| 贴到桌面 | ⌘ P | Ctrl + P |
| 取消 | Esc | Esc |

如果 Windows 上 Alt + A 被占用，应用会尝试 Alt + Shift + A。也可以单击托盘图标截图。

</details>

## 常见问题

<details>
<summary><strong>能识别哪些信息？截图会上传吗？</strong></summary>

可识别手机号、邮箱、IP 地址、部分凭证、人脸和二维码等，也会结合标签和版式定位姓名、住址、出生日期和证件号码。小黑猫按框的尺寸实时绘制，极小的区域可能只显示猫头或底色。

识别模型随软件安装，首次使用无需下载。普通截图只获取一次窗口位置和前后顺序。滚动截图和录制仅在你主动开始后连续采集选区，完成、取消或中断时停止。原图在内存中处理。录制时，应用将经过识别和打码的画面无损压缩到本机临时文件，保存或放弃后释放。临时文件最大 2 GiB，达到上限可能提前结束录制。漏识别的内容仍可能出现在这些画面里。应用不保留截图历史，不上传图片、视频或识别文字。识别报错的画面不会写进录制。

[查看识别范围、限制和测试结果](docs/verification.md)

</details>

<details>
<summary><strong>怎么切换界面语言？</strong></summary>

在 Mac 上点击菜单栏的小黑猫，或在 Windows 上右键点击托盘图标，打开「语言 / 語言 / Language」。默认勾选「跟随系统」，也可选择「简体中文」「繁體中文」或「English」。选择后重新打开菜单或开始下一次截图即可看到新语言，无需重启。SnapShade 会为当前用户记住选择，切回「跟随系统」会清除手动选择。

跟随系统时，Mac 使用系统为 SnapShade 指定的语言偏好，Windows 使用当前用户的显示语言。未匹配时使用英文。手动选择只影响 SnapShade 自己的界面，系统对话框及 Windows 安装和卸载界面仍使用系统语言。截图内容和离线识别规则保持不变。

</details>

<details>
<summary><strong>Mac 怎么跳过每次选屏？</strong></summary>

点击菜单栏的小黑猫，选择「截取区域」或直接按 Option + A。升级前请先保存未完成的截图并退出旧版，在原位置替换应用。

已有屏幕录制权限时，快捷键会直接截取鼠标所在屏幕。没有权限时使用 [macOS 系统选择器](https://developer.apple.com/videos/play/wwdc2023/10053/?time=395)，每次只请求所选屏幕的一张截图，无需进系统设置。想跳过选屏时，可主动在菜单栏选择「直接截图权限…」申请。系统若提示重新打开应用，请先保存当前截图。

首次从旧版临时签名切换到固定签名后，需要为新身份重新授权。若开关已开启但仍要求选屏，旧授权可能仍绑定旧版程序。确认签名不匹配后，可在「屏幕与系统录音」中单独移除 SnapShade 旧条目，再用当前版本申请。macOS 还可能单独询问是否允许直接访问，确认后即可使用快捷键。应用不会自行清除权限或更改系统信任。签名与隐私授权的关系见 [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)。

</details>

<details>
<summary><strong>Mac 怎么设置开机自动启动？</strong></summary>

点击菜单栏的小黑猫头像，选择「开机自动启动」。勾选后，当前用户下次登录这台 Mac 时 SnapShade 会在菜单栏启动。再次点击可关闭，不会退出当前应用。登录时不会自动截图。

开关使用 macOS 登录项，每次打开菜单都会读取系统状态。若显示「待系统允许」，点击可前往系统设置。普通启动不会重新打开已关闭的开关。建议将应用保存在固定位置，本地构建使用 `dist/mac/SnapShade.app`。Windows 版暂未提供此开关。

</details>

## 开发与测试

SnapShade 采用 C++17 共享识别与绘制逻辑，macOS 使用 AppKit 和 ScreenCaptureKit，Windows 使用 Win32。PP-OCRv6 Tiny 负责文字识别，YuNet 检测人脸，两者通过 ONNX Runtime 在 CPU 上运行。[百度 LAC](licenses/LAC-model.txt) 使用 FP16 权重和原始词典，由[本地 C++ 代码](src/lac)推断中文人名和地名，再结合原有规则决定遮挡范围。

[构建与复现](docs/build.md) · [识别范围与性能测试](docs/verification.md) · [小黑猫绘制代码](src/Sticker.cpp) · [第三方模型与许可](licenses/Models.txt)
