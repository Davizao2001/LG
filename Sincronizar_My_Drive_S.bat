@echo off
chcp 65001 >nul
title Sincronizar com My Drive (S:) - Disparos Black Friday LG
echo ======================================================================
echo   SINCRONIZANDO DISPAROS BLACK FRIDAY COM MY DRIVE (S:) DA LG
echo ======================================================================
echo.

if not exist "S:\" (
    echo [AVISO] O disco S:\ (My Drive) nao esta acessivel no momento.
    echo Certifique-se de conectar a VPN GlobalProtect da LG na barra de tarefas.
    echo.
    pause
    exit /b 1
)

set "DEST_DIR=S:\Disparos_Black_Friday_Milena"
set "DEST_MKT=S:\MKT PLAN\Disparos_Black_Friday_Milena"

if not exist "%DEST_DIR%" mkdir "%DEST_DIR%" 2>nul
if not exist "%DEST_MKT%" mkdir "%DEST_MKT%" 2>nul

echo Copiando arquivos para %DEST_DIR%...
copy /Y "%~dp0Disparos_Black_Friday.html" "%DEST_DIR%\" >nul
copy /Y "%~dp0Planilha_Cronograma_Base.xlsx" "%DEST_DIR%\" >nul 2>nul
copy /Y "%~dp0COMO_USAR.txt" "%DEST_DIR%\" >nul 2>nul

echo Copiando copia de seguranca para %DEST_MKT%...
copy /Y "%~dp0Disparos_Black_Friday.html" "%DEST_MKT%\" >nul
copy /Y "%~dp0Planilha_Cronograma_Base.xlsx" "%DEST_MKT%\" >nul 2>nul
copy /Y "%~dp0COMO_USAR.txt" "%DEST_MKT%\" >nul 2>nul

echo.
echo ======================================================================
echo   SINCRONIZACAO CONCLUIDA COM SUCESSO NO MY DRIVE (S:)\Disparos_Black_Friday_Milena!
echo ======================================================================
echo.
explorer.exe "%DEST_DIR%"
timeout /t 3 >nul
