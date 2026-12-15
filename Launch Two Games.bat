@echo off
rem Opens two copies of Mud and Blood for co-op testing on one PC:
rem   1. the modded one, through QuarterMaster 2 (profile "default"); while it runs, QM has put
rem      winmm.dll and the Mods link into the game folder
rem   2. a second one started directly from mnb.exe, which loads the same mods (works because
rem      of steam_appid.txt next to mnb.exe; delete that file to undo the trick)
rem Both copies are logged in as you and share the same save files.
rem In one copy: Multiplayer, HOST. In the other: Multiplayer, type 127.0.0.1, JOIN.

setlocal
if "%MNB_GAME_DIR%"=="" (set "GAME=D:\Games\Steam\steamapps\common\MudandBlood") else (set "GAME=%MNB_GAME_DIR%")
if "%MNB_QM_DIR%"=="" (set "QM=D:\Games\QuarterMaster") else (set "QM=%MNB_QM_DIR%")
if not exist "%QM%\qm.exe" (
    echo Could not find QuarterMaster's qm.exe in "%QM%".
    echo Set MNB_QM_DIR to your QuarterMaster folder.
    pause
    exit /b 1
)

if not exist "%GAME%\mnb.exe" (
    echo Could not find mnb.exe in "%GAME%".
    echo Set MNB_GAME_DIR to your Mud and Blood folder.
    pause
    exit /b 1
)
if not exist "%GAME%\steam_appid.txt" (
    echo steam_appid.txt is missing next to mnb.exe, so the second copy can't start.
    echo Create it with the single line 1391530 and run this again.
    pause
    exit /b 1
)

echo Starting modded Mud and Blood through QuarterMaster...
start "QuarterMaster" /D "%QM%" "%QM%\qm.exe" launch --profile default

echo Waiting for it to load before starting the second copy...
timeout /t 10 /nobreak >nul

echo Starting the second copy...
start "" /D "%GAME%" "%GAME%\mnb.exe"
endlocal
