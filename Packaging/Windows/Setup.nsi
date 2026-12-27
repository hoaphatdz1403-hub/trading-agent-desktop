Unicode true
!include "MUI2.nsh"
!include "x64.nsh"
!include "LogicLib.nsh"
!ifdef NSIS_WIN32_MAKENSIS
  !define SRCSEP "\"
!else
  !define SRCSEP "/"
!endif
!define ARP "Software\Microsoft\Windows\CurrentVersion\Uninstall\TradingAgent"
!ifdef LEGACY_045
  !define APPVER "0.4.5"
  !define PEVER "0.4.5.1"
  !define PRODUCT "Trading Agent"
!else
  !define APPVER "0.4.6"
  !define PEVER "0.4.6.0"
  !define PRODUCT "Trading Agent Desktop"
!endif
Name "Trading Agent ${APPVER}"
OutFile "${OUTPUT}"
!ifdef SIGNTOOL
  ; NSIS embeds its own uninstaller. Both commands must succeed before packing.
  !uninstfinalize 'call "${SIGNTOOL}" sign ${STORE_FLAG} /s My /sha1 ${SIGNER} /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 "%1"' = 0
  !uninstfinalize 'call "${SIGNTOOL}" verify /pa /all /tw "%1"' = 0
!else ifdef EXPORT_UNINSTALLER
  ; Capture exactly the program NSIS embeds, for review before any signing.
  !uninstfinalize 'cmd /D /C copy /Y "%1" "${EXPORT_UNINSTALLER}" >NUL' = 0
!else ifdef IMPORT_UNINSTALLER
  ; Only the release script can supply the previously checked, signed result.
  !uninstfinalize 'cmd /D /C copy /Y "${IMPORT_UNINSTALLER}" "%1" >NUL' = 0
!endif
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Trading Agent"
!ifdef LEGACY_045
  SetCompressor /SOLID lzma
!else
  SetCompressor /SOLID zlib
!endif
ManifestDPIAware true
VIProductVersion "${PEVER}"
VIAddVersionKey /LANG=1049 "ProductName" "${PRODUCT}"
VIAddVersionKey /LANG=1049 "ProductVersion" "${PEVER}"
VIAddVersionKey /LANG=1049 "FileVersion" "${PEVER}"
VIAddVersionKey /LANG=1049 "FileDescription" "Установка Trading Agent для Windows 11"
VIAddVersionKey /LANG=1049 "LegalCopyright" "Trading Agent"
!define MUI_ICON "${APPICON}"
!define MUI_UNICON "${APPICON}"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TITLE "Установка Trading Agent"
!define MUI_WELCOMEPAGE_TEXT "Бесплатное приложение для анализа акций и облигаций.$\r$\n$\r$\nПрограмма будет доступна в меню «Пуск» и на рабочем столе текущего пользователя. Для интерфейса нужен Microsoft Edge WebView2.$\r$\n$\r$\nРежим «Котировки» работает без ключа. Для анализа с ИИ подключите свою модель.$\r$\n$\r$\nАналитика данных не является индивидуальной инвестиционной рекомендацией."
!insertmacro MUI_PAGE_WELCOME
!ifndef LEGACY_045
  !define MUI_LICENSEPAGE_TEXT_TOP "Данные и конфиденциальность. Доступ к сети зависит от выбранного режима."
  !define MUI_LICENSEPAGE_TEXT_BOTTOM "Прочитайте правила работы с данными. Если они вам подходят, нажмите «Далее»."
  !define MUI_LICENSEPAGE_BUTTON "Далее"
  !define MUI_PAGE_HEADER_TEXT "Конфиденциальность"
  !define MUI_PAGE_HEADER_SUBTEXT "Сведения об источниках и хранении данных"
  !insertmacro MUI_PAGE_LICENSE "${APPDIR}${SRCSEP}PRIVACY.md"
!endif
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\TradingAgent.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Запустить Trading Agent"
!insertmacro MUI_PAGE_FINISH
!define MUI_UNCONFIRMPAGE_TEXT_TOP "Приложение и его ярлыки будут удалены. История и защищённые настройки останутся в %LOCALAPPDATA%\TradingAgent\Data. Выгруженные документы сохранятся."
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Russian"

!macro checkRunning
  System::Call 'kernel32::OpenMutexW(i 0x100000, i 0, w "Local\TradingAgentDesktop032") p.r0'
  ${If} $0 != 0
    System::Call 'kernel32::CloseHandle(p r0)'
    MessageBox MB_ICONEXCLAMATION|MB_OK "Сначала закройте Trading Agent." /SD IDOK
    SetErrorLevel 2
    Abort
  ${EndIf}
!macroend

Function .onInit
  SetShellVarContext current
  SetRegView 64
  ReadRegStr $0 HKLM "SOFTWARE\Microsoft\Windows NT\CurrentVersion" "CurrentBuildNumber"
  ${IfNot} ${RunningX64}
  ${OrIf} $0 < 22000
    MessageBox MB_ICONSTOP|MB_OK "Требуется Windows 11 с поддержкой приложений x64." /SD IDOK
    SetErrorLevel 3
    Abort
  ${EndIf}
  !insertmacro checkRunning
FunctionEnd

Section
  SetOutPath "$INSTDIR"
  SetOverwrite on
  File "${APPDIR}${SRCSEP}TradingAgent.exe"
  File "${APPDIR}${SRCSEP}Microsoft.Web.WebView2.Core.dll"
  File "${APPDIR}${SRCSEP}Microsoft.Web.WebView2.WinForms.dll"
  File "${APPDIR}${SRCSEP}MoexRoot.crt"
  !ifndef LEGACY_045
    File "${APPDIR}${SRCSEP}LICENSE-TradingAgent.txt"
    File "${APPDIR}${SRCSEP}THIRD_PARTY_NOTICES.md"
    File "${APPDIR}${SRCSEP}PRIVACY.md"
  !endif
  File "${APPDIR}${SRCSEP}LICENSE.txt"
  File "${APPDIR}${SRCSEP}NOTICE.txt"
  SetOutPath "$INSTDIR\runtimes\win-x64\native"
  File "${APPDIR}${SRCSEP}runtimes${SRCSEP}win-x64${SRCSEP}native${SRCSEP}WebView2Loader.dll"
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Trading Agent.lnk" "$INSTDIR\TradingAgent.exe"
  CreateShortcut "$DESKTOP\Trading Agent.lnk" "$INSTDIR\TradingAgent.exe"
  WriteRegStr HKCU "${ARP}" "DisplayName" "Trading Agent"
  WriteRegStr HKCU "${ARP}" "DisplayVersion" "${APPVER}"
  WriteRegStr HKCU "${ARP}" "DisplayIcon" "$INSTDIR\TradingAgent.exe"
  WriteRegStr HKCU "${ARP}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${ARP}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${ARP}" "NoModify" 1
  WriteRegDWORD HKCU "${ARP}" "NoRepair" 1
SectionEnd

Function un.onInit
  SetShellVarContext current
  SetRegView 64
  !insertmacro checkRunning
FunctionEnd

Section "Uninstall"
  Delete "$INSTDIR\TradingAgent.exe"
  Delete "$INSTDIR\Microsoft.Web.WebView2.Core.dll"
  Delete "$INSTDIR\Microsoft.Web.WebView2.WinForms.dll"
  Delete "$INSTDIR\runtimes\win-x64\native\WebView2Loader.dll"
  RMDir "$INSTDIR\runtimes\win-x64\native"
  RMDir "$INSTDIR\runtimes\win-x64"
  RMDir "$INSTDIR\runtimes"
  Delete "$INSTDIR\MoexRoot.crt"
  !ifndef LEGACY_045
    Delete "$INSTDIR\LICENSE-TradingAgent.txt"
    Delete "$INSTDIR\THIRD_PARTY_NOTICES.md"
    Delete "$INSTDIR\PRIVACY.md"
  !endif
  Delete "$INSTDIR\LICENSE.txt"
  Delete "$INSTDIR\NOTICE.txt"
  Delete "$INSTDIR\Uninstall.exe"
  Delete "$DESKTOP\Trading Agent.lnk"
  Delete "$SMPROGRAMS\Trading Agent.lnk"
  DeleteRegKey HKCU "${ARP}"
  RMDir "$INSTDIR"
SectionEnd
