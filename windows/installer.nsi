; KAT-TODO installer: one click, no admin rights, like an app from a store.
Unicode true
!define APP "KAT-TODO"
!define EXE "KAT-TODO.exe"
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\KAT-TODO"

Name "${APP}"
Caption "Installing ${APP}"
OutFile "dist\KAT-TODO-Setup.exe"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\KAT-TODO"
SetCompressor /SOLID lzma
Icon "build\icon.ico"
UninstallIcon "build\icon.ico"
BrandingText "KAT-TODO"
ShowInstDetails nevershow
ShowUninstDetails nevershow
AutoCloseWindow true

VIProductVersion "1.0.0.0"
VIAddVersionKey "ProductName" "KAT-TODO"
VIAddVersionKey "FileDescription" "KAT-TODO installer"
VIAddVersionKey "CompanyName" "Logesh"
VIAddVersionKey "FileVersion" "1.0.0"
VIAddVersionKey "ProductVersion" "1.0.0"
VIAddVersionKey "LegalCopyright" ""

Page instfiles
UninstPage instfiles

Section "Install"
  ; close a running copy first, so an update can replace it
  nsExec::Exec 'taskkill /IM "${EXE}" /F'
  Sleep 500
  SetOutPath "$INSTDIR"
  File /r "dist\win-unpacked\*.*"
  WriteUninstaller "$INSTDIR\Uninstall KAT-TODO.exe"
  CreateShortCut "$SMPROGRAMS\KAT-TODO.lnk" "$INSTDIR\${EXE}" "" "$INSTDIR\${EXE}" 0
  CreateShortCut "$DESKTOP\KAT-TODO.lnk" "$INSTDIR\${EXE}" "" "$INSTDIR\${EXE}" 0
  WriteRegStr HKCU "${UNKEY}" "DisplayName" "KAT-TODO"
  WriteRegStr HKCU "${UNKEY}" "DisplayIcon" "$INSTDIR\${EXE}"
  WriteRegStr HKCU "${UNKEY}" "DisplayVersion" "1.0.0"
  WriteRegStr HKCU "${UNKEY}" "Publisher" "Logesh"
  WriteRegStr HKCU "${UNKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNKEY}" "UninstallString" '"$INSTDIR\Uninstall KAT-TODO.exe"'
  WriteRegDWORD HKCU "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNKEY}" "NoRepair" 1
  WriteRegDWORD HKCU "${UNKEY}" "EstimatedSize" 320000
SectionEnd

Function .onInstSuccess
  Exec '"$INSTDIR\${EXE}"'
FunctionEnd

Section "Uninstall"
  nsExec::Exec 'taskkill /IM "${EXE}" /F'
  Sleep 500
  Delete "$SMPROGRAMS\KAT-TODO.lnk"
  Delete "$DESKTOP\KAT-TODO.lnk"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "com.logesh.kattodo"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "KAT-TODO"
  DeleteRegKey HKCU "${UNKEY}"
  RMDir /r "$INSTDIR"
  ; the to-do list in %APPDATA%\KAT-TODO is kept, so reinstalling brings it back
SectionEnd
