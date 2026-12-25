; DiscordLite installer (NSIS) — one double-click setup, per-user, no admin.
; Installs the native Rust watcher to %USERPROFILE%\DiscordLite, registers
; the logon Scheduled Task, Start Menu shortcuts, and a Settings/Apps
; uninstall entry. Upgrades stop the old watcher (waking Discord first).
; Build (Linux): NSISDIR=<nsis share dir> makensis discordlite.nsi
; Build (Windows): makensis discordlite.nsi

Unicode True
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!insertmacro GetSize

!define APPNAME "DiscordLite"
!define VERSION "2.0.1"
!define PUBLISHER "Ahmad Fajar Permadi"
!define UNINSTKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\DiscordLite"

Name "${APPNAME} ${VERSION}"
OutFile "..\dist\DiscordLite-Setup-v${VERSION}.exe"
InstallDir "$PROFILE\DiscordLite"
InstallDirRegKey HKCU "Software\DiscordLite" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
BrandingText "DiscordLite — FreezeWhilePlaying resource saver for Discord"

VIProductVersion "2.0.1.0"
VIAddVersionKey "ProductName" "DiscordLite"
VIAddVersionKey "FileDescription" "DiscordLite Setup"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "LegalCopyright" "MIT License"

!define MUI_ICON "..\assets\logo.ico"
!define MUI_UNICON "..\assets\logo.ico"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "Start DiscordLite now"
!define MUI_FINISHPAGE_RUN_FUNCTION "StartWatcher"
!define MUI_FINISHPAGE_LINK "DiscordLite on GitHub"
!define MUI_FINISHPAGE_LINK_LOCATION "https://github.com/ahmadfajarpermadi/discord-lite"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function StartWatcher
  nsExec::ExecToLog 'schtasks.exe /run /tn "DiscordLite"'
FunctionEnd

; Stop a running watcher from a previous install, waking Discord first so
; nothing is left frozen while files are replaced.
Function StopOldWatcher
  IfFileExists "$INSTDIR\Stop-DiscordLite.ps1" 0 +3
    nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "$INSTDIR\Stop-DiscordLite.ps1"'
    Goto done
  IfFileExists "$INSTDIR\DiscordLite.exe" 0 +2
    nsExec::ExecToLog '"$INSTDIR\DiscordLite.exe" --resume-all'
  nsExec::ExecToLog 'schtasks.exe /end /tn "DiscordLite"'
  nsExec::ExecToLog 'taskkill.exe /im DiscordLite.exe /f'
  Sleep 500
  done:
FunctionEnd

Section "DiscordLite" SecMain
  SetOutPath "$INSTDIR"
  Call StopOldWatcher

  File "..\src\DiscordLite.exe"
  File "..\src\DiscordLite.ps1"
  File "..\src\Stop-DiscordLite.ps1"
  File "..\src\Start-DiscordLite.bat"
  File "..\src\Stop-DiscordLite.bat"
  File "Register-DiscordLiteTask.ps1"
  File "..\LICENSE"
  File "..\assets\logo.png"

  WriteUninstaller "$INSTDIR\Uninstall.exe"

  ; Autostart: logon Scheduled Task in the interactive session.
  DetailPrint "Registering logon autostart task..."
  nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "$INSTDIR\Register-DiscordLiteTask.ps1"'
  Pop $0
  ${If} $0 != 0
    MessageBox MB_ICONEXCLAMATION "DiscordLite files were installed, but registering the autostart task failed (code $0). You can start it manually from the Start Menu shortcut."
  ${EndIf}

  ; Start Menu shortcuts.
  CreateDirectory "$SMPROGRAMS\DiscordLite"
  CreateShortcut "$SMPROGRAMS\DiscordLite\Start DiscordLite.lnk" \
    "$SYSDIR\schtasks.exe" '/run /tn "DiscordLite"' "$INSTDIR\DiscordLite.exe"
  CreateShortcut "$SMPROGRAMS\DiscordLite\Stop DiscordLite.lnk" \
    "$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" \
    '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "$INSTDIR\Stop-DiscordLite.ps1"' \
    "$INSTDIR\DiscordLite.exe"
  CreateShortcut "$SMPROGRAMS\DiscordLite\Uninstall DiscordLite.lnk" \
    "$INSTDIR\Uninstall.exe" "" "$INSTDIR\Uninstall.exe"

  ; Settings > Apps uninstall entry (per-user).
  WriteRegStr HKCU "Software\DiscordLite" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayName" "DiscordLite"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${UNINSTKEY}" "Publisher" "${PUBLISHER}"
  WriteRegStr HKCU "${UNINSTKEY}" "DisplayIcon" "$INSTDIR\DiscordLite.exe"
  WriteRegStr HKCU "${UNINSTKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINSTKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINSTKEY}" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINSTKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINSTKEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${UNINSTKEY}" "EstimatedSize" "$0"
SectionEnd

Section "Uninstall"
  ; Wake Discord and stop the watcher before removing anything.
  IfFileExists "$INSTDIR\Stop-DiscordLite.ps1" 0 +3
    nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "$INSTDIR\Stop-DiscordLite.ps1"'
    Goto wake_done
  IfFileExists "$INSTDIR\DiscordLite.exe" 0 +2
    nsExec::ExecToLog '"$INSTDIR\DiscordLite.exe" --resume-all'
  wake_done:
  nsExec::ExecToLog 'schtasks.exe /end /tn "DiscordLite"'
  nsExec::ExecToLog 'schtasks.exe /delete /tn "DiscordLite" /f'
  nsExec::ExecToLog 'taskkill.exe /im DiscordLite.exe /f'
  Sleep 500

  Delete "$SMPROGRAMS\DiscordLite\Start DiscordLite.lnk"
  Delete "$SMPROGRAMS\DiscordLite\Stop DiscordLite.lnk"
  Delete "$SMPROGRAMS\DiscordLite\Uninstall DiscordLite.lnk"
  RMDir "$SMPROGRAMS\DiscordLite"

  Delete "$INSTDIR\DiscordLite.exe"
  Delete "$INSTDIR\DiscordLite.ps1"
  Delete "$INSTDIR\Stop-DiscordLite.ps1"
  Delete "$INSTDIR\Start-DiscordLite.bat"
  Delete "$INSTDIR\Stop-DiscordLite.bat"
  Delete "$INSTDIR\Register-DiscordLiteTask.ps1"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\logo.png"
  Delete "$INSTDIR\discordlite.log"
  Delete "$INSTDIR\discordlite.lock"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"

  DeleteRegKey HKCU "${UNINSTKEY}"
  DeleteRegKey HKCU "Software\DiscordLite"
SectionEnd
