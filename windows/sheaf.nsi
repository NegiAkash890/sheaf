; The installer of Sheaf for Windows. Made by pack.ps1, which says what goes in. It installs for one person, asks for no rights, and puts
; nothing outside its own folder but a line in the Start menu and the entry in Settings > Apps.
Unicode true
ManifestDPIAware true
SetCompressor /SOLID lzma
RequestExecutionLevel user
!include MUI2.nsh
!include LogicLib.nsh
!include x64.nsh
!include WinVer.nsh

Name "${NAME}"
OutFile "${OUT}"
!ifdef TEST
InstallDir "${PACK}\installed"
!else
InstallDir "$LOCALAPPDATA\Programs\Sheaf"
!endif
BrandingText "Sheaf ${VERSION}"
VIProductVersion "${VERSION}.0"
VIAddVersionKey ProductName "Sheaf"
VIAddVersionKey FileDescription "Sheaf, installer"
VIAddVersionKey FileVersion "${VERSION}"
VIAddVersionKey ProductVersion "${VERSION}"
VIAddVersionKey LegalCopyright "Apache-2.0"
!define KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${ID}"

!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_WELCOMEPAGE_TITLE "Sheaf ${VERSION}"
!define MUI_WELCOMEPAGE_TEXT "Sheaf reads your messy folders and gathers what belongs together, on this PC only.$\r$\n$\r$\nIt takes ${KB} KB. Nothing else is needed."
!define MUI_FINISHPAGE_TITLE "Sheaf is ready"
!define MUI_FINISHPAGE_TEXT "You find it in the Start menu."
!define MUI_FINISHPAGE_RUN "$INSTDIR\sheaf.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Open Sheaf"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

; A Sheaf that runs is asked to close, and has ten seconds to finish what it writes.
!macro CLOSE un
Function ${un}CloseSheaf
  ${If} ${FileExists} "$INSTDIR\sheaf.exe"
    ExecWait '"$INSTDIR\sheaf.exe" --quit'
    StrCpy $1 0
    again:
      ClearErrors
      FileOpen $0 "$INSTDIR\sheaf-cli.exe" a
      ${IfNot} ${Errors}
        FileClose $0
        Return
      ${EndIf}
      IntOp $1 $1 + 1
      Sleep 500
      ${If} $1 < 20
        Goto again
      ${EndIf}
      MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "Sheaf is still open. Close it, then try again." /SD IDCANCEL IDRETRY more
      Abort
    more:
      StrCpy $1 0
      Goto again
  ${EndIf}
FunctionEnd
!macroend
!insertmacro CLOSE ""
!insertmacro CLOSE "un."

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "Sheaf needs a 64-bit Windows." /SD IDOK
    Abort
  ${EndIf}
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_ICONSTOP "Sheaf needs Windows 10 or 11." /SD IDOK
    Abort
  ${EndIf}
  ; What draws the window comes with Windows 11, and with Windows 10 when it is up to date.
  SetRegView 64
  ReadRegStr $0 HKLM "SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}" "pv"
  ${If} $0 == ""
    ReadRegStr $0 HKCU "Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}" "pv"
  ${EndIf}
  ${If} $0 == ""
    MessageBox MB_YESNO|MB_ICONQUESTION "Windows is missing WebView2, which draws Sheaf's window. It is free, from Microsoft.$\r$\n$\r$\nOpen its page now?" /SD IDNO IDNO skip
    ExecShell open "https://go.microsoft.com/fwlink/p/?LinkId=2124703"
    skip:
  ${EndIf}
FunctionEnd

Section
  Call CloseSheaf
  !include "${PACK}\in.nsh"
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateShortcut "$SMPROGRAMS\${NAME}.lnk" "$INSTDIR\sheaf.exe"
  WriteRegStr HKCU "${KEY}" "DisplayName" "${NAME}"
  WriteRegStr HKCU "${KEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${KEY}" "DisplayIcon" "$INSTDIR\sheaf.exe"
  WriteRegStr HKCU "${KEY}" "Publisher" "Sheaf"
  WriteRegStr HKCU "${KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${KEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${KEY}" "EstimatedSize" ${KB}
  WriteRegDWORD HKCU "${KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${KEY}" "NoRepair" 1
SectionEnd

Section Uninstall
  Call un.CloseSheaf
  !include "${PACK}\out.nsh"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${NAME}.lnk"
  DeleteRegKey HKCU "${KEY}"
  !ifndef TEST
  ; The library is what Sheaf read and what was named by hand. The files themselves were never in it.
  ${If} ${FileExists} "$LOCALAPPDATA\app.sheaf.windows\*.*"
    MessageBox MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2 "Delete Sheaf's library too: collections, names and history?$\r$\n$\r$\nYour own files stay where they are either way." /SD IDNO IDNO stays
    RMDir /r "$LOCALAPPDATA\app.sheaf.windows"
    stays:
  ${EndIf}
  !endif
SectionEnd
