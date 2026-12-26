Unicode true
!include "MUI2.nsh"
!include "x64.nsh"
!include "LogicLib.nsh"
!define ARP "Software\Microsoft\Windows\CurrentVersion\Uninstall\TradingAgent"
Name "Trading Agent 0.4.5"
OutFile "${OUTPUT}"
!ifdef SIGNTOOL
  ; NSIS embeds its own uninstaller. Both commands must succeed before packing.
  !uninstfinalize 'call "${SIGNTOOL}" sign ${STORE_FLAG} /s My /sha1 ${SIGNER} /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 "%1"' = 0
  !uninstfinalize 'call "${SIGNTOOL}" verify /pa /all /tw "%1"' = 0
!endif
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Trading Agent"
SetCompressor /SOLID lzma
ManifestDPIAware true
VIProductVersion "0.4.5.1"
VIAddVersionKey /LANG=1049 "ProductName" "Trading Agent"
VIAddVersionKey /LANG=1049 "ProductVersion" "0.4.5"
VIAddVersionKey /LANG=1049 "FileVersion" "0.4.5"
VIAddVersionKey /LANG=1049 "FileDescription" "Установка Trading Agent для Windows 11"
VIAddVersionKey /LANG=1049 "LegalCopyright" "Trading Agent"
!define MUI_ICON "${APPICON}"
!define MUI_UNICON "${APPICON}"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TITLE "Установка Trading Agent"
!define MUI_WELCOMEPAGE_TEXT "Бесплатное приложение для анализа акций и облигаций.$\r$\n$\r$\nПрограмма будет доступна в меню «Пуск» и на рабочем столе текущего пользователя. Для интерфейса нужен Microsoft Edge WebView2.$\r$\n$\r$\nРежим «Котировки» работает без ключа. Для анализа с ИИ подключите свою модель.$\r$\n$\r$\nАналитика данных не является индивидуальной инвестиционной рекомендацией."
!insertmacro MUI_PAGE_WELCOME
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
  File "${APPDIR}/TradingAgent.exe"
  File "${APPDIR}/Microsoft.Web.WebView2.Core.dll"
  File "${APPDIR}/Microsoft.Web.WebView2.WinForms.dll"
  File "${APPDIR}/MoexRoot.crt"
  File "${APPDIR}/LICENSE.txt"
  File "${APPDIR}/NOTICE.txt"
  SetOutPath "$INSTDIR\runtimes\win-x64\native"
  File "${APPDIR}/runtimes/win-x64/native/WebView2Loader.dll"
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Trading Agent.lnk" "$INSTDIR\TradingAgent.exe"
  CreateShortcut "$DESKTOP\Trading Agent.lnk" "$INSTDIR\TradingAgent.exe"
  WriteRegStr HKCU "${ARP}" "DisplayName" "Trading Agent"
  WriteRegStr HKCU "${ARP}" "DisplayVersion" "0.4.5"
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
  Delete "$INSTDIR\LICENSE.txt"
  Delete "$INSTDIR\NOTICE.txt"
  Delete "$INSTDIR\Uninstall.exe"
  Delete "$DESKTOP\Trading Agent.lnk"
  Delete "$SMPROGRAMS\Trading Agent.lnk"
  DeleteRegKey HKCU "${ARP}"
  RMDir "$INSTDIR"
SectionEnd
