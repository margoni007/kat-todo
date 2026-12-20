; Custom NSIS hooks included by electron-builder (see windows/package.json build.nsis.include).
!include "LogicLib.nsh"

!macro _katTodoCloseRunning
  Push $0
  Push $1
  ExpandEnvStrings $0 "%USERNAME%"
  ${If} $0 != ""
    ; Attempt a graceful close for the current user's instance only, then force-close if still running.
    nsExec::Exec 'taskkill /FI "USERNAME eq $0" /IM "KAT-TODO.exe"'
    Pop $1
    Sleep 750
    nsExec::Exec 'taskkill /FI "USERNAME eq $0" /IM "KAT-TODO.exe" /F'
    Pop $1
    Sleep 300
  ${EndIf}
  Pop $1
  Pop $0
!macroend

!macro customInit
  !insertmacro _katTodoCloseRunning
!macroend

!macro customUnInit
  !insertmacro _katTodoCloseRunning
!macroend

!macro customUnInstall
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "KAT-TODO"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "electron.app.KAT-TODO"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "com.logesh.kattodo"
  ; User tasks and settings in %APPDATA%\KAT-TODO are preserved (deleteAppDataOnUninstall: false).
!macroend
