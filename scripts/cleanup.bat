@echo off
REM ===========================================================================
REM Batch 6 - Windshield HUD workspace cleanup (Windows).
REM
REM DELETES (build intermediates & junk only):
REM   build\  .dart_tool\  .idea\  *.iml  .flutter-plugins*  .packages
REM   docs\frames\  palette.png  android\.gradle\  ios\Pods\  *.tmp  *.bak
REM   .DS_Store  Thumbs.db
REM
REM PRESERVES (never touched):
REM   lib\  test\  docs\ (all committed docs incl. images & storyboard;
REM   docs\showcase.mp4|gif are deliverables)  scripts\  platform\  .github\
REM   pubspec.yaml  pubspec.lock  analysis_options.yaml  .gitignore  README.md
REM   WindshieldHUD-release.apk / .aab / .ipa (root installers)
REM
REM Usage:
REM   scripts\cleanup.bat --dry-run   REM list only, delete nothing
REM   scripts\cleanup.bat             REM actually delete
REM ===========================================================================
setlocal enabledelayedexpansion
cd /d "%~dp0.."

set DRY=0
if "%~1"=="--dry-run" set DRY=1
set REMOVED=0

echo ==^> cleanup (DRY=!DRY!)

call :CLEANDIR build
call :CLEANDIR .dart_tool
call :CLEANDIR .idea
call :CLEANDIR android\.gradle
call :CLEANDIR ios\Pods
call :CLEANDIR docs\frames

REM File-level junk (recursive)
for /f "delims=" %%F in ('dir /s /b /a-d *.tmp *.bak .DS_Store Thumbs.db *.iml 2^>nul') do call :REMOVE "%%F"
for /f "delims=" %%F in ('dir /b /a-d .flutter-plugins .flutter-plugins-dependencies .packages palette.png 2^>nul') do call :REMOVE "%%F"

echo ==^> done: !REMOVED! item(s) removed
endlocal & exit /b 0

:CLEANDIR
if "%~1"=="" exit /b 0
if exist "%~1\" (
  if "!DRY!"=="1" (echo WOULD REMOVE: %~1) else (rmdir /s /q "%~1" && echo removed: %~1)
  set /a REMOVED+=1
)
exit /b 0

:REMOVE
if "%~1"=="" exit /b 0
if "!DRY!"=="1" (echo WOULD REMOVE: %~1) else (del /q "%~1" && echo removed: %~1)
set /a REMOVED+=1
exit /b 0
