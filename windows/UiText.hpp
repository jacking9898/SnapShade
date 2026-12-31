#pragma once
#include <cstdint>

namespace win::ui {
// Explicit values are persisted per user. System means the value is absent.
enum class Language : std::uint32_t { System = 0, Simplified = 1, Traditional = 2, English = 3 };
inline constexpr Language languageOptions[]{
    Language::System, Language::Simplified, Language::Traditional, Language::English
};

constexpr Language storedLanguage(std::uint32_t value) {
    for (auto option : languageOptions)
        if (static_cast<std::uint32_t>(option) == value) return option;
    return Language::System;
}

// Use the Windows display language, independent of the keyboard and date format.
// Keep the installer and uninstaller's SelectLanguage mapping in sync.
constexpr Language languageFor(std::uint16_t id, Language preference = Language::System) {
    if (preference != Language::System) return preference;
    switch (id) {
    case 0x0004: case 0x0804: case 0x1004: case 0x7804: // Hans, China, Singapore, neutral
        return Language::Simplified;
    case 0x0404: case 0x0c04: case 0x1404: case 0x7c04: // Taiwan, Hong Kong, Macao, Hant
        return Language::Traditional;
    default:
        return Language::English;
    }
}

Language language();
Language languagePreference();
bool setLanguagePreference(Language preference);
struct Text {
    const wchar_t *english, *simplified, *traditional;
    constexpr const wchar_t* operator()(Language lang) const {
        return lang == Language::Simplified ? simplified :
               lang == Language::Traditional ? traditional : english;
    }
    const wchar_t* operator()() const { return (*this)(language()); }
};

inline constexpr Text trayTip{L"SnapShade · Offline redaction", L"SnapShade · 本地自动打码", L"SnapShade · 本機自動遮罩"};
inline constexpr Text capture{L"Capture area", L"截取区域", L"擷取範圍"};
inline constexpr Text help{L"How to use SnapShade", L"使用说明", L"使用說明"};
inline constexpr Text checkUpdate{L"Check for Updates…", L"检查更新…", L"檢查更新…"};
inline constexpr Text checking{
    L"Checking GitHub for updates. Right-click this icon to cancel the check or download.",
    L"正在从 GitHub 检查更新。右键点击托盘图标可取消检查或下载。",
    L"正在從 GitHub 檢查更新。在系統匣圖示上按右鍵即可取消檢查或下載。"};
inline constexpr Text cancelCheck{L"Cancel Update Check", L"取消检查更新", L"取消檢查更新"};
inline constexpr Text cancelDownload{L"Cancel Download", L"取消下载", L"取消下載"};
inline constexpr Text canceling{L"Canceling…", L"正在取消…", L"正在取消…"};
inline constexpr Text upToDate{L"You're up to date.", L"已是最新版本。", L"已是最新版本。"};
inline constexpr Text installUpdate{
    L"Downloaded and verified. Quit SnapShade and start the update installer now?",
    L"新版已下载并校验通过。现在退出 SnapShade 并启动安装程序吗？",
    L"新版已下載並通過驗證。現在結束 SnapShade 並啟動安裝程式嗎？"};
inline constexpr Text portableUpdate{
    L"Portable ZIP downloaded and verified. Quit SnapShade, extract the entire ZIP to a new folder, then open SnapShade.exe.",
    L"便携版已下载并校验通过。请退出 SnapShade，将压缩包完整解压到新目录，再打开 SnapShade.exe。",
    L"免安裝版已下載並通過驗證。請結束 SnapShade，將壓縮檔完整解壓縮至新資料夾，再開啟 SnapShade.exe。"};
inline constexpr Text networkError{
    L"Could not reach GitHub or finish downloading. Please try again later.",
    L"无法连接 GitHub 或下载未完成，请稍后重试。", L"無法連線至 GitHub 或下載未完成，請稍後再試。"};
inline constexpr Text invalidUpdate{
    L"No matching package could be verified. SnapShade has not been updated.",
    L"未找到匹配的更新包或校验失败，已停止更新。", L"找不到相符的更新檔或驗證失敗，已停止更新。"};
inline constexpr Text storeError{
    L"Could not save the update. Check your Downloads folder and Windows security notifications.",
    L"无法保存更新包，请检查下载目录和 Windows 安全通知。", L"無法儲存更新檔，請檢查下載資料夾和 Windows 安全性通知。"};
inline constexpr Text launchError{
    L"Setup could not start. SnapShade is still running.",
    L"未能启动安装程序，SnapShade 仍在运行。", L"無法啟動安裝程式，SnapShade 仍在執行。"};
inline constexpr Text languageTitle{L"Language", L"语言", L"語言"};
inline constexpr Text followSystem{L"Follow System", L"跟随系统", L"跟隨系統"};
inline constexpr Text languageError{
    L"Couldn't save your language preference.", L"无法保存语言设置。", L"無法儲存語言設定。"};
constexpr const wchar_t* languageLabel(Language option, Language display) {
    switch (option) {
    case Language::Simplified: return L"简体中文";
    case Language::Traditional: return L"繁體中文";
    case Language::English: return L"English";
    default: return followSystem(display);
    }
}

inline constexpr Text exit{L"Quit SnapShade", L"退出 SnapShade", L"結束 SnapShade"};
inline constexpr Text trayTitle{L"Capture from the tray icon", L"请从托盘图标开始截图", L"請從系統匣圖示開始截圖"};
inline constexpr Text shortcutTitle{L"Press ", L"按 ", L"按 "};
inline constexpr Text shortcutAction{L" to capture and redact", L"，截图并自动打码", L"，截圖並自動遮罩"};
inline constexpr Text shortcutBusy{L"The default shortcut is already in use.\n", L"默认快捷键已被占用。\n", L"預設快速鍵已被占用。\n"};
inline constexpr Text instructions{
    L"Click the tray icon to capture or right-click it for the menu. Detection runs on your PC and may miss details. Check the image before sharing.\n\n"
    L"Click a highlighted window, drag to select an area, or press Ctrl + A for the full screen. Drag the edges to resize or the size label to move the selection.\n\n"
    L"Drag on empty space to add a mask. Drag a cat to move it or its edges to resize. Right-click a cat to remove it. Press Ctrl + Z or click Undo to restore it.\n\n"
    L"Record captures silent video. Finish to save as MP4 or GIF. Check moving masks before sharing.\n\n"
    L"Enter copies, Ctrl + S saves, Tab moves the toolbar, and Esc cancels.",
    L"左键点击托盘图标也可截图，右键打开菜单。识别仅在本机进行，可能遗漏，请检查后再导出。\n\n"
    L"单击高亮的窗口选中整窗，拖动自由框选，Ctrl + A 全屏。拖动外框边角调整范围，拖尺寸标签移动选区。\n\n"
    L"在选区空白处拖动补遮。拖小黑移动，拖边角缩放。右键点小黑删除遮挡，按 Ctrl + Z 或点击撤销可恢复。\n\n"
    L"点「录制」录下选区内的无声画面，结束后可选 MP4 或 GIF。请在分享前检查移动中的遮挡。\n\n"
    L"回车复制，Ctrl + S 保存，Tab 移动工具栏，Esc 取消。",
    L"按一下系統匣圖示也可截圖，按右鍵開啟選單。辨識只在本機進行，可能有遺漏，請確認後再匯出。\n\n"
    L"按一下反白的視窗即可選取整個視窗，拖曳可自由框選，按 Ctrl + A 選取全螢幕。拖曳外框邊角可調整範圍，拖曳尺寸標籤可移動選取範圍。\n\n"
    L"在空白處拖曳可新增遮罩。拖曳小黑可移動遮罩，拖曳邊角可調整大小。在小黑上按右鍵可移除遮罩，按 Ctrl + Z 或點選「復原」可還原。\n\n"
    L"按「錄製」錄下選取範圍內的無聲畫面，結束後可選 MP4 或 GIF。請在分享前檢查移動中的遮罩。\n\n"
    L"按 Enter 複製，Ctrl + S 儲存，Tab 移動工具列，Esc 取消。"};
inline constexpr Text start{L"Start capture", L"开始截图", L"開始截圖"};
inline constexpr Text dismiss{L"Got it", L"知道了", L"知道了"};

inline constexpr Text captureError{L"Couldn't capture this screen.", L"无法截取当前屏幕。", L"無法擷取目前的螢幕。"};
inline constexpr Text exportError{
    L"Couldn't export the image. Check the clipboard or save location and try again.",
    L"无法导出，请检查剪贴板占用或保存路径后重试。",
    L"無法匯出，請檢查剪貼簿是否被占用或確認儲存位置後再試一次。"};
inline constexpr Text pngFilter{L"PNG image (*.png)\0*.png\0", L"PNG 图像 (*.png)\0*.png\0", L"PNG 圖片 (*.png)\0*.png\0"};
inline constexpr Text font{L"Segoe UI", L"Microsoft YaHei UI", L"Microsoft JhengHei UI"};
inline constexpr Text autoCount{L"Auto ", L"自动 ", L"自動 "};
inline constexpr Text addedCount{L" · Added ", L" · 手动 ", L" · 手動 "};
inline constexpr Text scanning{L"Scanning…", L"识别中…", L"辨識中…"};
inline constexpr Text copyPending{L"Copy after scan…", L"识别后复制…", L"辨識後複製…"};
inline constexpr Text savePending{L"Save after scan…", L"识别后保存…", L"辨識後儲存…"};
inline constexpr Text scanError{L"Scan failed", L"识别失败", L"辨識失敗"};
inline constexpr Text addMask{L"Drag to mask", L"空白处拖动补遮", L"拖曳以新增遮罩"};
inline constexpr Text resizeMask{L"Drag to resize", L"拖边缩放 · 右键删除", L"拖曳縮放 · 右鍵移除"};
inline constexpr Text moveMask{L"Right-click to delete", L"拖动小黑 · 右键删除", L"拖曳移動 · 右鍵移除"};
inline constexpr Text reselect{L"Drag to reselect", L"拖动重新框选", L"拖曳以重新選取"};
inline constexpr Text resizeCrop{L"Resize selection", L"拖动边框调整范围", L"拖曳外框調整範圍"};
inline constexpr Text moveCrop{L"Move selection", L"拖动尺寸移动选区", L"拖曳尺寸移動選區"};
inline constexpr Text pinHint{L"Pin to desktop", L"贴到桌面", L"釘選到桌面"};
inline constexpr Text pinPending{L"Pin after scan…", L"识别后贴图…", L"辨識後釘選…"};
inline constexpr Text markHint{L"Drag to draw", L"拖动绘制", L"拖曳繪製"};
inline constexpr Text textHint{L"Click · Enter to finish", L"点击输入 · 回车完成", L"點選輸入 · Enter 完成"};
inline constexpr Text ocrHint{L"Extract text", L"提取文字", L"擷取文字"};
inline constexpr Text textEmpty{L"No visible text. Clipboard unchanged.", L"没有可提取的文字，剪贴板已保留。", L"沒有可擷取的文字，已保留剪貼簿。"};
inline constexpr Text textReview{L"Masked and partial blocks omitted. Copy this text?", L"已跳过打码和超出选区的文字块。复制这些文字？", L"已略過遮罩及超出選取範圍的文字區塊。複製這些文字？"};
inline constexpr Text scrollHint{L"Scroll first, then edit", L"先滚动，再标注", L"先捲動，再標註"};
inline constexpr Text scrollStart{L"Scroll down slowly · Alt+A finishes", L"在选区内缓慢向下滚动", L"在選取範圍內緩慢向下捲動"};
inline constexpr Text scrollMismatch{L"Paused · Return to last overlap", L"拼接暂停 · 请回到上个画面", L"拼接暫停 · 請回到上個畫面"};
inline constexpr Text scrollLimit{L"Limit · Finish saves partial image", L"已到上限 · 仅保留已拼接部分", L"已達上限 · 僅保留已拼接部分"};
inline constexpr Text scrollFailed{L"Choose a larger scrolling area and retry.", L"请扩大选区或重新开始滚动截图。", L"請擴大選取範圍或重新捲動截圖。"};
inline constexpr Text scrollDone{L"Finish", L"完成", L"完成"};
inline constexpr Text scrollCancel{L"Cancel", L"取消", L"取消"};
inline constexpr Text scrollName{L"Scrolling capture", L"滚动截图", L"捲動截圖"};
inline constexpr Text recordName{L"Record MP4 / GIF", L"录制 MP4 / GIF", L"錄製 MP4 / GIF"};
inline constexpr Text recordTitle{L"Record this area?", L"录制这个区域？", L"錄製此範圍？"};
inline constexpr Text recordDetails{
    L"Record up to 60 seconds of silent video at this fixed position. Automatic masks are detected again. Manual masks are tracked. Annotations are omitted.\n\nMoving details may be missed. Check the result before sharing. Finish to choose MP4 or GIF.",
    L"固定录制选区内的无声画面，最长 60 秒。自动遮挡将重新识别，即使之前已移除。手动遮挡会跟随画面，标注不录入。\n\n移动中可能漏遮，请在分享前检查。结束后可选 MP4 或 GIF。",
    L"固定錄製選取範圍內的無聲畫面，最長 60 秒。自動遮罩會重新辨識，即使先前已移除。手動遮罩會跟隨畫面，標註不錄入。\n\n移動中可能遺漏，請在分享前檢查。結束後可選 MP4 或 GIF。"};
inline constexpr Text recordStart{L"Start recording", L"开始录制", L"開始錄製"};
inline constexpr Text recordLive{L"Recording", L"录制中", L"錄製中"};
inline constexpr Text recordStopping{L"Finishing redaction…", L"正在完成打码…", L"正在完成遮罩…"};
inline constexpr Text recordSaving{L"Saving…", L"正在保存…", L"正在儲存…"};
inline constexpr Text recordTruncated{
    L"Recording stopped early because the cache limit was reached or disk space is low. You can save the completed portion.",
    L"录制缓存达到上限或磁盘空间不足，录制已提前结束。你可以保存已完成打码的部分。",
    L"錄製快取達到上限或磁碟空間不足，錄製已提前結束。你可以儲存已完成遮罩的部分。"};
inline constexpr Text recordFailed{
    L"Recording stopped. Check the selection, display and available disk space. No video was saved.",
    L"录制已停止，未保存文件。请检查选区大小、显示器和可用磁盘空间。", L"錄製已停止，未儲存檔案。請檢查範圍大小、顯示器和可用磁碟空間。"};
inline constexpr Text recordSaveFailed{
    L"Could not save. Try another location or format. MP4 requires Windows Media Foundation and an H.264 encoder (HEVC for larger resolutions).",
    L"保存失败，请换个位置或格式。MP4 需要 Windows 媒体组件和 H.264 编码器，超大分辨率需要 HEVC 编码器。",
    L"儲存失敗，請更換位置或格式。MP4 需要 Windows 媒體元件和 H.264 編碼器，超大解析度需要 HEVC 編碼器。"};
inline constexpr Text mp4File{L"MP4 at original resolution (*.mp4)", L"MP4 原始分辨率 (*.mp4)", L"MP4 原始解析度 (*.mp4)"};
inline constexpr Text gifFile{L"Animated GIF (*.gif)", L"GIF 动图 (*.gif)", L"GIF 動圖 (*.gif)"};
inline constexpr Text gifSize{L"Choose the GIF size", L"选择 GIF 尺寸", L"選擇 GIF 尺寸"};
inline constexpr Text gifSizeDetails{
    L"Choose the maximum long edge. The final dimensions are shown on the right. Smaller recordings stay at their original size.",
    L"选择长边上限。右侧是导出尺寸，较小的画面保持原始大小。",
    L"選擇長邊上限。右側是匯出尺寸，較小的畫面保持原始大小。"};
inline constexpr Text saveGif{L"Save GIF", L"保存 GIF", L"儲存 GIF"};
inline constexpr Text buttons[]{
    {L"Mask", L"打码", L"遮罩"}, {L"Box", L"矩形", L"矩形"},
    {L"Oval", L"椭圆", L"橢圓"}, {L"Arrow", L"箭头", L"箭頭"},
    {L"Pen", L"画笔", L"畫筆"}, {L"Text", L"文字", L"文字"},
    {L"Undo", L"撤销", L"復原"}, {L"Scroll", L"滚动", L"捲動"},
    {L"Record", L"录制", L"錄製"},
    {L"OCR", L"提字", L"擷取"}, {L"Pin", L"贴图", L"釘選"}, {L"Reselect", L"重选", L"重選"},
    {L"Save", L"保存", L"儲存"}, {L"Cancel", L"取消", L"取消"}, {L"Copy", L"复制", L"複製"}};
inline constexpr Text aim{L"Drag to select  ·  Ctrl + A All  ·  Esc Cancel",
                          L"拖动框选   ·   Ctrl + A 全屏   ·   Esc 取消",
                          L"拖曳選取   ·   Ctrl + A 全螢幕   ·   Esc 取消"};
inline constexpr Text aimWindow{L"Click a window  ·  Drag to select  ·  Esc Cancel",
                                L"单击选窗口   ·   拖动框选   ·   Esc 取消",
                                L"點選視窗   ·   拖曳框選   ·   Esc 取消"};
} // namespace win::ui
