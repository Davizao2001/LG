@echo off
chcp 65001 >nul
title Sincronizador de Preços e Estoque Ao Vivo — LG.com Brasil
echo ======================================================================
echo   SINCRONIZANDO PREÇOS E ESTOQUE EM TEMPO REAL COM O SITE DA LG.COM
echo ======================================================================
echo.

if exist "S:\" (
    echo [OK] Disco S:\ (My Drive) conectado. Sincronizacao ativa para toda a equipe!
) else (
    echo [AVISO] Disco S:\ nao detectado. Os precos serao atualizados na sua pasta local!
    echo ^(Conecte a VPN GlobalProtect para sincronizar automaticamente com a pasta da Milena^).
)
echo.
echo Executando consulta automatica as paginas oficiais da LG...
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0sincronizar_precos_live.ps1"

echo.
echo ======================================================================
echo   SINCRONIZACAO CONCLUIDA!
echo ======================================================================
echo.
echo Pressione qualquer tecla para abrir o Painel atualizado...
pause >nul
start "" "%~dp0Disparos_Black_Friday.html"
