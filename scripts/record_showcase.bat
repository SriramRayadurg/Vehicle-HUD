@echo off
REM ===========================================================================
REM Batch 5 - Windshield HUD showcase capture pipeline (Windows).
REM Decoupled from Batch 4 installer builds; safe to re-run anytime.
REM
REM Produces:
REM   docs\showcase.mp4  - 36 s, H.264 yuv420p, 1280 wide, < 10 MB target
REM   docs\showcase.gif  - GitHub-ready, STRICTLY < 10,485,760 bytes
REM
REM Requirements: flutter + ffmpeg on PATH.
REM ===========================================================================
setlocal enabledelayedexpansion
cd /d "%~dp0.."

set GIF_LIMIT=10485760
set CAPTURE_FPS=10

where ffmpeg >nul 2>nul || (echo ERROR: ffmpeg not found on PATH & exit /b 1)
where flutter >nul 2>nul || (echo ERROR: flutter not found on PATH & exit /b 1)

echo ==^> [1/4] headless frame capture (docs\frames)
if exist docs\frames rmdir /s /q docs\frames
mkdir docs\frames
set SHOWCASE_CAPTURE=1
REM `call` is REQUIRED: flutter is itself a .bat shim; without `call`, control
REM transfers to flutter.bat and never returns to this script.
call flutter test test\showcase_capture_test.dart
if not exist docs\frames\frame_0359.png (echo ERROR: capture incomplete & exit /b 1)

echo ==^> [2/4] docs\showcase.mp4 (H.264 yuv420p)
ffmpeg -y -framerate %CAPTURE_FPS% -i docs\frames\frame_%%04d.png ^
  -vf "scale=1280:-2:flags=lanczos,format=yuv420p" ^
  -c:v libx264 -crf 28 -preset veryslow -movflags +faststart ^
  -t 36 docs\showcase.mp4
if errorlevel 1 (echo ERROR: mp4 encode failed & exit /b 1)

echo ==^> [3/4] two-pass palette GIF (size-guard ladder)
REM Candidate ladder per spec: width / fps / palette colors.
set ATTEMPTS=3
set /a A=0
:LOOP
set /a A+=1
if !A! EQU 1 (set W=720& set F=10& set C=128)
if !A! EQU 2 (set W=640& set F=10& set C=128)
if !A! EQU 3 (set W=540& set F=8&  set C=64)
echo     attempt !A!: width=!W! fps=!F! colors=!C!
ffmpeg -y -i docs\showcase.mp4 -vf "fps=!F!,scale=!W!:-1:flags=lanczos,palettegen=max_colors=!C!:stats_mode=diff" -frames:v 1 palette.png
if errorlevel 1 (echo ERROR: palettegen failed & exit /b 1)
ffmpeg -y -i docs\showcase.mp4 -i palette.png -lavfi "fps=!F!,scale=!W!:-1:flags=lanczos [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=3" -loop 0 docs\showcase.gif
if errorlevel 1 (echo ERROR: paletteuse failed & exit /b 1)
for %%A in (docs\showcase.gif) do set GSIZE=%%~zA
echo     showcase.gif: !GSIZE! bytes (limit %GIF_LIMIT%)
if !GSIZE! LSS %GIF_LIMIT% (
  echo     GIF within limit - done.
  goto CLEANUP
)
if !A! EQU %ATTEMPTS% (
  echo ERROR: GIF still >= %GIF_LIMIT% bytes after full ladder
  del /q palette.png
  exit /b 1
)
goto LOOP

:CLEANUP
echo ==^> [4/4] cleanup
del /q palette.png
rmdir /s /q docs\frames
dir docs\showcase.mp4 docs\showcase.gif
echo Showcase media generated (root-level media ignored by git; see .gitignore / LFS notes in README).
endlocal
