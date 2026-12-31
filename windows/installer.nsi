Unicode true
RequestExecutionLevel user
Name "SnapShade"
OutFile "..\dist\SnapShade-0.1.19-win-x64-setup.exe"
InstallDir "$LOCALAPPDATA\Programs\SnapShade"
SetCompressor /SOLID lzma
SetCompressorDictSize 16
ManifestDPIAware true
VIProductVersion 0.1.19.0
VIAddVersionKey ProductName "SnapShade"
VIAddVersionKey FileDescription "SnapShade"
VIAddVersionKey FileVersion "0.1.19"
VIAddVersionKey LegalCopyright "SnapShade"

!include "MUI2.nsh"
!include "WinVer.nsh"
!include "x64.nsh"
!include "FileFunc.nsh"
!define UninstallKey "Software\Microsoft\Windows\CurrentVersion\Uninstall\SnapShade"
!define MUI_ICON "SnapShade.ico"
!define MUI_UNICON "SnapShade.ico"
!define MUI_WELCOMEPAGE_TITLE "$(WelcomeTitle)"
!define MUI_WELCOMEPAGE_TEXT "$(WelcomeText)"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\SnapShade.exe"
!define MUI_FINISHPAGE_RUN_NOTCHECKED
!define MUI_FINISHPAGE_RUN_TEXT "$(OpenApp)"
!define MUI_PAGE_CUSTOMFUNCTION_SHOW UpdateFinish
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "TradChinese"

LangString WelcomeTitle ${LANG_ENGLISH} "Install SnapShade"
LangString WelcomeTitle ${LANG_SIMPCHINESE} "安装 SnapShade"
LangString WelcomeTitle ${LANG_TRADCHINESE} "安裝 SnapShade"
LangString WelcomeText ${LANG_ENGLISH} "Capture screenshots and automatically hide sensitive information. The included models work offline.$\r$\n$\r$\nSnapShade installs for your user account only. Open it from the Start menu. It won't launch at sign-in."
LangString WelcomeText ${LANG_SIMPCHINESE} "截图并自动遮挡敏感信息。识别模型随程序安装，可离线使用。$\r$\n$\r$\n仅安装到当前用户的应用目录，可从开始菜单启动。不会设置开机自启。"
LangString WelcomeText ${LANG_TRADCHINESE} "截圖並自動遮蔽敏感資訊。辨識模型隨程式安裝，可離線使用。$\r$\n$\r$\n僅供目前使用者安裝，可從「開始」功能表啟動。登入時不會自動啟動。"
LangString OpenApp ${LANG_ENGLISH} "Open SnapShade"
LangString OpenApp ${LANG_SIMPCHINESE} "打开 SnapShade"
LangString OpenApp ${LANG_TRADCHINESE} "開啟 SnapShade"
LangString CloseFirst ${LANG_ENGLISH} "Right-click the tray icon, choose Quit SnapShade, and try again."
LangString CloseFirst ${LANG_SIMPCHINESE} "请先右键点击托盘图标，退出 SnapShade 后重试。"
LangString CloseFirst ${LANG_TRADCHINESE} "請在系統匣圖示上按右鍵，結束 SnapShade 後再試一次。"
LangString WindowsVersion ${LANG_ENGLISH} "SnapShade requires 64-bit Windows 10 or later."
LangString WindowsVersion ${LANG_SIMPCHINESE} "该版本需要 64 位 Windows 10 或更新系统。"
LangString WindowsVersion ${LANG_TRADCHINESE} "此版本需要 64 位元的 Windows 10 或更新版本。"
LangString NameConflict ${LANG_ENGLISH} "An item with the same name already exists in the installation folder or Start menu. Setup was canceled to protect existing files."
LangString NameConflict ${LANG_SIMPCHINESE} "安装目录或开始菜单已存在同名项目。为保护现有文件，安装已取消。"
LangString NameConflict ${LANG_TRADCHINESE} "安裝目錄或「開始」功能表已有同名項目。為保護現有檔案，已取消安裝。"
LangString MissingInstall ${LANG_ENGLISH} "No matching installation record was found. Uninstall canceled."
LangString MissingInstall ${LANG_SIMPCHINESE} "未找到对应安装记录，已取消卸载。"
LangString MissingInstall ${LANG_TRADCHINESE} "找不到相符的安裝記錄，已取消解除安裝。"

; Use the display language for this user on both install and uninstall.
!macro SelectLanguage
    System::Call 'kernel32::GetUserDefaultUILanguage() i.r0'
    IntOp $0 $0 & 0xffff
    ${If} $0 = 0x0004
    ${OrIf} $0 = 0x0804
    ${OrIf} $0 = 0x1004
    ${OrIf} $0 = 0x7804
        StrCpy $LANGUAGE ${LANG_SIMPCHINESE}
    ${ElseIf} $0 = 0x0404
    ${OrIf} $0 = 0x0c04
    ${OrIf} $0 = 0x1404
    ${OrIf} $0 = 0x7c04
        StrCpy $LANGUAGE ${LANG_TRADCHINESE}
    ${Else}
        StrCpy $LANGUAGE ${LANG_ENGLISH}
    ${EndIf}
!macroend

; Use the same explicit list in both directions. Additional files are never swept up.
!macro Item action path
    !if "${action}" == "install"
        File "..\dist\Windows\${path}"
    !else
        Delete "$INSTDIR\${path}"
    !endif
!macroend
!macro Payload action
    !insertmacro Item ${action} "SnapShade.exe"
    !insertmacro Item ${action} "onnxruntime.dll"
    !insertmacro Item ${action} "onnxruntime_providers_shared.dll"
    !insertmacro Item ${action} "vcruntime140.dll"
    !insertmacro Item ${action} "vcruntime140_1.dll"
    !insertmacro Item ${action} "msvcp140.dll"
    !insertmacro Item ${action} "msvcp140_1.dll"
    !if "${action}" == "install"
        SetOutPath "$INSTDIR\models"
    !endif
    !insertmacro Item ${action} "models\det.onnx"
    !insertmacro Item ${action} "models\rec.onnx"
    !insertmacro Item ${action} "models\yunet.onnx"
    !insertmacro Item ${action} "models\dict.txt"
    !insertmacro Item ${action} "models\model.fp16"
    !insertmacro Item ${action} "models\q2b.dic"
    !insertmacro Item ${action} "models\tag.dic"
    !insertmacro Item ${action} "models\word.dic"
    !if "${action}" == "install"
        SetOutPath "$INSTDIR\licenses"
    !endif
    !insertmacro Item ${action} "licenses\Models.txt"
    !insertmacro Item ${action} "licenses\YuNet.txt"
    !insertmacro Item ${action} "licenses\ONNXRuntime.txt"
    !insertmacro Item ${action} "licenses\PaddleOCR.txt"
    !insertmacro Item ${action} "licenses\LAC.txt"
    !insertmacro Item ${action} "licenses\LAC-model.txt"
    !insertmacro Item ${action} "licenses\LAC.sha256"
    !insertmacro Item ${action} "licenses\ThirdPartyNotices.txt"
    !insertmacro Item ${action} "licenses\License-VC.txt"
!macroend

!macro RequireClosed
    FindWindow $0 "SnapShade.Desktop"
    ${If} $0 != 0
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(CloseFirst)" /SD IDOK
        Abort
    ${EndIf}
!macroend

; Only an explicitly requested in-app update defaults to reopening SnapShade.
Function UpdateFinish
    ${GetParameters} $0
    ${If} $0 == "/UPDATE"
        ${NSD_Check} $mui.FinishPage.Run
    ${EndIf}
FunctionEnd

Function .onInit
    !insertmacro SelectLanguage
    ${IfNot} ${RunningX64}
    ${OrIfNot} ${AtLeastWin10}
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(WindowsVersion)" /SD IDOK
        Abort
    ${EndIf}
    SetShellVarContext current
    SetRegView 64
    StrCpy $INSTDIR "$LOCALAPPDATA\Programs\SnapShade"
    ReadRegStr $0 HKCU "${UninstallKey}" "InstallLocation"
    ${If} $0 != $INSTDIR
        ${If} ${FileExists} "$INSTDIR\*.*"
        ${OrIf} ${FileExists} "$SMPROGRAMS\SnapShade.lnk"
            MessageBox MB_OK|MB_ICONEXCLAMATION "$(NameConflict)" /SD IDOK
            Abort
        ${EndIf}
    ${EndIf}
FunctionEnd

Section "SnapShade"
    !insertmacro RequireClosed
    SetOutPath "$INSTDIR"
    !insertmacro Payload install
    SetOutPath "$INSTDIR"
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    CreateShortcut "$SMPROGRAMS\SnapShade.lnk" "$INSTDIR\SnapShade.exe"
    WriteRegStr HKCU "${UninstallKey}" "DisplayName" "SnapShade"
    WriteRegStr HKCU "${UninstallKey}" "DisplayVersion" "0.1.19"
    WriteRegStr HKCU "${UninstallKey}" "DisplayIcon" "$INSTDIR\SnapShade.exe"
    WriteRegStr HKCU "${UninstallKey}" "InstallLocation" "$INSTDIR"
    WriteRegStr HKCU "${UninstallKey}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegDWORD HKCU "${UninstallKey}" "NoModify" 1
    WriteRegDWORD HKCU "${UninstallKey}" "NoRepair" 1
SectionEnd

Function un.onInit
    !insertmacro SelectLanguage
    SetShellVarContext current
    SetRegView 64
    ReadRegStr $0 HKCU "${UninstallKey}" "InstallLocation"
    ${If} $INSTDIR != "$LOCALAPPDATA\Programs\SnapShade"
    ${OrIf} $INSTDIR != $0
        MessageBox MB_OK|MB_ICONEXCLAMATION "$(MissingInstall)" /SD IDOK
        Abort
    ${EndIf}
FunctionEnd

Section "Uninstall"
    !insertmacro RequireClosed
    !insertmacro Payload uninstall
    Delete "$SMPROGRAMS\SnapShade.lnk"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR\models"
    RMDir "$INSTDIR\licenses"
    RMDir "$INSTDIR"
    DeleteRegKey HKCU "${UninstallKey}"
    DeleteRegValue HKCU "Software\SnapShade" "UILanguage"
    DeleteRegKey /ifempty HKCU "Software\SnapShade"
SectionEnd
