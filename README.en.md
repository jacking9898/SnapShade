<p align="center">
  <img src="docs/images/snapshade.png" width="92" alt="SnapShade black cat on a mint background">
</p>

<h1 align="center">SnapShade</h1>

<p align="center">
  <a href="README.md">简体中文</a> &nbsp;·&nbsp; <strong>English</strong>
</p>

<p align="center">
  <strong>Take a screenshot or record a clip. Let black cats cover sensitive details.</strong><br>
  Detection runs offline on macOS and Windows. All models are included.
</p>

<p align="center">
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-mac-arm64-reduced.zip"><strong>Mac · Compact</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-mac-arm64.zip">Mac · Standard</a> &nbsp;·&nbsp;
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-win-x64-setup.exe"><strong>Windows · Installer</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SnapShade-0.1.19-win-x64.zip">Windows · Portable</a>
</p>

<p align="center">
  <sub><a href="https://github.com/jacking9898/SnapShade/releases/tag/v0.1.19">v0.1.19</a> &nbsp;·&nbsp; <a href="#chinese-names-and-addresses">Chinese names and addresses</a> &nbsp;·&nbsp; Native-resolution MP4 &nbsp;·&nbsp; Three GIF sizes &nbsp;·&nbsp; <a href="#check-for-updates">Check for updates</a></sub>
</p>

<p align="center">
  <img src="docs/images/recording-redaction.gif" width="800" alt="Black cats follow a phone number on a moving profile card and cover an email address as it appears.">
  <br>
  <sub>SnapShade 0.1.18 detected the details on this fictional profile and exported the 4-second GIF. Watch the second row as the email appears.</sub>
</p>

## Chinese names and addresses

When you share a team roster, the names beside the email addresses can identify people too. **v0.1.19** adds Baidu LAC on Mac and Windows. It can spot Chinese names without a “Name” label and flag Chinese street addresses that include a building or house number. The model works offline with no extra setup.

| v0.1.18 · 3 emails masked | v0.1.19 · 3 names and 3 emails masked |
| :---: | :---: |
| ![The original scan masks emails but leaves the names visible in the left column](docs/images/members-018.png) | ![The new scan masks both columns and keeps the status of each member visible](docs/images/members-019.png) |

Both Mac previews show the same fictional roster with no manual edits. LAC works on the text PaddleOCR reads. It can miss small or blurry text, names in conversations and addresses split across lines. **Review the result and drag over any gaps before sharing.** [See the 16 test cases](docs/verification.md#lac) (in Chinese).

## Record once, then choose MP4 or GIF

1. Press **Option + A** on Mac or **Alt + A** on Windows. Click a highlighted window or drag to select an area. On Mac, recording requires [Direct Capture Permission](#mac-capture-permission).
2. Wait for the scan to finish. Drag over anything it missed, then click the **camera** in the toolbar and start recording.
3. Return to your app and work inside the selected area. The recording stays fixed on the screen even if you move the window. It captures up to **60 seconds** of silent video and leaves out screenshot annotations.
4. Click **Stop** on Mac or **Finish** on Windows, or press the capture shortcut again. Cancel to return to the original screenshot.
5. On Mac, drag the slider to review the frames, then choose **Save MP4…** or **Save GIF…**. On Windows, choose the file type in the Save dialog.

| Format | When to use it | Output size |
| --- | --- | --- |
| MP4 | Code, web pages and small text | Preserves the selection’s original pixels. An odd width or height adds one pixel of padding on the right or bottom. |
| GIF | A looping demo | Limit the longer side to **960 px** for smaller files, **1440 px** by default or **1920 px** for more detail. Smaller selections stay at their original size. |

The Mac preview scales to fit the window. The actual MP4 dimensions appear on the right. Set **GIF max side (px)** below the preview. On Windows, choose the size after selecting GIF and a save location.

SnapShade tracks both automatic and manual masks as content moves. It scans each frame for new details, so an automatic mask you removed may reappear. Recording runs at up to 10 fps and slows down when detection takes longer.

> [!IMPORTANT]
> Fast scrolling, zooming and switching pages can expose sensitive details. **Review the entire clip before sharing it.**

## Take a screenshot

![The Mac editor automatically masks a name, phone number, email address, street address and QR code on a sample profile.](docs/images/contact-editor.png)

Press **Option + A** on Mac or **Alt + A** on Windows. You can click or drag immediately.

- **Window** — Move the pointer over the target. A green outline shows the bounds and pixel dimensions. Click to select the topmost window under the pointer.
- **Area** — Drag to select any rectangle, even over a highlighted window. Drag an edge or corner to resize the selection, or drag the size label to move it. Press **R** to start over.
- **Mac menu bar** — When the menu bar is visible, hover over the Apple menu, an app menu or the clock. Click to select the whole bar or drag across part of it.

| Hover over a window | Click to edit |
| :---: | :---: |
| ![The sample order window has a green outline and a size label.](docs/images/window-hover.png) | ![The editor shows resize handles, a toolbar and an extra mask over the address.](docs/images/order-editor.png) |

SnapShade captures the pixels visible on screen. For a complete window, bring it to the front and keep it on one display.

### Check and adjust masks

Small print, glare, tilted ID cards and addresses split across lines can fool detection. **Wait for the scan and check the result before copying or saving.** If you click Copy or Save early, SnapShade carries out the request as soon as the scan succeeds.

- Drag across an uncovered area to add a mask. Drag the cat to move it or a corner to resize it.
- Right-click a mask to remove it. On Mac, Control-click also works. Use Undo to restore it.
- Press **Enter** to copy the image or use **Save** to export a PNG.

| Original | Exported PNG |
| :---: | :---: |
| ![A fictional order with sample recipient details.](docs/images/order-before.png) | ![Three cats cover the recipient, phone number and address while leaving the field labels visible.](docs/images/order-after.png) |

In this Mac editor demo, the name and phone masks were preset. We dragged over the address and exported the result on the right.

SnapShade fills each mask with opaque mint green before drawing the cat. Copies, saved PNGs and desktop pins combine the image, masks and annotations into a single bitmap. A recipient can’t lift the cat off the exported image to reveal the covered pixels.

The cat changes pose as you drag. It sits in square areas, stretches along horizontal or vertical text and can share a long line with up to three other cats. Tiny masks may show just a head or the opaque fill.

![A sitting cat, a reclining cat, two cats along a wide strip and a cat along a vertical strip.](docs/images/cat-poses.png)

### Annotate and pin

![A sample order with cat masks, a red rectangle and an arrow. The pointer is over Scrolling capture.](docs/images/capture-tools.png)

Hover over a tool to see its name. Choose the rectangle, ellipse, arrow or pen and drag to draw in red. An arrow points where you release the button. For text, choose **Text**, click and type. Press **Enter** to confirm or **Esc** to discard the current text. Undo removes one edit at a time.

Red annotations highlight details. Switch back to **Mask** to protect sensitive information.

After the scan, click the pin or press **⌘ P** / **Ctrl + P** to keep the screenshot on top at its original location. Drag to move it. Double-click or right-click to close it. You can pin multiple screenshots.

### Capture a scrolling page

1. Select just the scrolling content, excluding fixed sidebars and browser controls. Click **Scrolling capture** (the up and down arrows) before editing any masks or adding annotations. Mac requires [Direct Capture Permission](#mac-capture-permission).
2. Wait for **Cancel** and **Finish** to appear. Move the pointer over the document and scroll down slowly. The floating bar shows the stitched image height.
3. Click **Finish** to review the seams and masks in the editor. You can keep a partial image if capture stops unexpectedly. **Cancel** returns to your initial screenshot.

If **Finish** becomes disabled on Mac, scroll back until the previous section overlaps again, then continue. Solid colors, repeating patterns, video and fast scrolling can interfere with stitching.

Capture stops at 32,768 pixels in height or about 33.55 million pixels in total, whichever comes first. The preview fits your screen. Copying and saving preserve the original resolution.

### Extract text

After scanning, choose **Extract text** or press **⌘ T** / **Ctrl + T**. Review the text in reading order and click Copy to update your clipboard.

Only text blocks fully inside the selection and clear of every mask are included. Covering a single character excludes its entire block. Run extraction again after moving, adding or removing a mask. Annotations neither hide recognized text nor add new text to the result.

## Install and update

- **macOS 14 or later, Apple Silicon** — We recommend the compact build. It includes the same features and only the runtime components the models need. Unzip the download and open `SnapShade.app`. Click the cat in the menu bar and choose **Capture Area**, or use the shortcut.
- **Windows 10 or 11, x64** — Run the installer or extract the entire portable ZIP and open `SnapShade.exe`. Click the tray icon to capture. If Alt + A is taken, SnapShade tries Alt + Shift + A.

The Mac app is self-signed and has no Apple notarization. The Windows app and installer are unsigned. The Windows build was cross-compiled and still needs testing on a Windows PC. Your system may warn about an unknown publisher.

[SHA-256 checksums](https://github.com/jacking9898/SnapShade/releases/download/v0.1.19/SHA256SUMS) · [All releases](https://github.com/jacking9898/SnapShade/releases)

### Check for updates

Click the Mac menu bar cat or right-click the Windows tray icon and choose **Check for Updates…**. If your version lacks this option, download the current release above and quit the old app before replacing it.

The updater contacts GitHub Releases only when you request a check. If a newer stable version is available, it downloads the matching package and verifies its size and SHA-256 checksum. Update prompts wait until capture ends. Images and recognized text stay on your device.

- **Mac** — SnapShade also verifies the app’s signing identity. Click **Install and Restart**. If the app folder is read-only, save the ZIP and install it manually.
- **Windows installer** — Confirm to launch the setup wizard. You can reopen SnapShade when setup finishes.
- **Windows portable** — SnapShade shows you the downloaded ZIP. Quit the old copy, extract the entire archive and run `SnapShade.exe` from the new folder.

## Shortcuts

| Action | macOS | Windows |
| --- | --- | --- |
| Start a capture or stop recording | Option + A | Alt + A |
| Select the entire screen | ⌘ A | Ctrl + A |
| Remove a mask | Right-click or Control-click | Right-click |
| Undo | ⌘ Z | Ctrl + Z |
| Select again | R | R |
| Move the toolbar | Tab | Tab |
| Copy | Enter or ⌘ C | Enter or Ctrl + C |
| Save PNG | ⌘ S | Ctrl + S |
| Extract text | ⌘ T | Ctrl + T |
| Pin to desktop | ⌘ P | Ctrl + P |
| Cancel | Esc | Esc |

## Detection and privacy

SnapShade can detect phone numbers, email addresses, IP addresses, some credentials, faces and QR codes. It also uses labels and layout to locate names, street addresses, dates of birth and ID numbers. See [detection coverage, limitations and test results](docs/verification.md) (in Chinese).

The models ship with the app and work offline from first launch. SnapShade processes the original image in memory, keeps no screenshot history and never uploads images, video or recognized text.

- A regular screenshot reads window positions and stacking order once. Continuous capture of the selected area starts only when you begin scrolling capture or recording. It stops on completion, cancellation or interruption.
- During recording, SnapShade applies masks and compresses the resulting frames losslessly into a local temporary file. A failed scan keeps that frame out of the recording. **Anything detection misses can still appear in the file.** The 2 GiB limit can end a recording early. SnapShade releases the file when you save or discard the clip.

## Settings

### Language

Open **Language** from the Mac menu bar icon or the Windows tray icon’s context menu. Choose **Follow System** (the default), **简体中文**, **繁體中文** or **English**. Reopen the menu or start another capture to see the change. SnapShade remembers your selection for your user account. Choosing **Follow System** clears the override.

SnapShade follows the app language preference on macOS or the display language on Windows, falling back to English. System dialogs and the Windows installer and uninstaller keep their system language. Language changes leave detection rules unchanged.

### Mac capture permission

With Screen Recording permission, **Option + A** captures the display under your pointer directly. For a single screenshot without that permission, use the [macOS screen picker](https://developer.apple.com/videos/play/wwdc2023/10053/?time=395).

To skip the picker or enable recording and scrolling capture, choose **Direct Capture Permission…** from the menu bar. Save any unfinished screenshot before reopening the app if macOS requests it. macOS may also ask you to allow direct access.

When updating manually, quit the old app and replace it in the same location. Switching from an older temporary signature to a stable signing identity may require fresh permission. If the picker keeps appearing even with permission on, check whether the entry belongs to an older signing identity. If confirmed, remove only the old SnapShade entry under **Screen & System Audio Recording** and request access from the current app. SnapShade never resets permissions or changes system trust settings. See [Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

### Open at login on Mac

Choose **Open at Login** from the menu bar to start SnapShade at your next login. It starts in the menu bar with capture idle. Turning this off leaves the current session running. If the item says **Approval Required**, click it to open System Settings.

Keep the app at a stable path, such as `dist/mac/SnapShade.app` for a local build. This switch is currently available on Mac only.

## Development and testing

SnapShade shares its C++17 detection and drawing code across platforms. The Mac app uses AppKit and ScreenCaptureKit. Windows uses Win32. PP-OCRv6 Tiny recognizes text and YuNet detects faces. Both run locally on the CPU through ONNX Runtime. The [C++ implementation](src/lac) of [Baidu LAC](licenses/LAC-model.txt) uses FP16 weights and the original dictionaries to find Chinese names and locations. SnapShade combines those matches with its masking rules.

On macOS, follow the [build guide](docs/build.md) to prepare the dependencies, then run these tests from the repository root. The recording test needs access to the system video encoder and uses synthetic frames.

```sh
./scripts/test.sh
./mac/tests/recording.sh
```

[Detection and performance tests](docs/verification.md) · [Cat drawing code](src/Sticker.cpp) · [Third-party models and licenses](licenses/Models.txt)
