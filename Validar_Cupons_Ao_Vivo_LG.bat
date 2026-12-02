@echo off
chcp 65001 >nul
title Validador Ao Vivo de Cupons e Mapa de SKUs — LG.com Brasil
echo ================================================================================
echo   VALIDADOR AO VIVO DE CUPONS E ELEGIBILIDADE POR PRODUTO / SKU (LG.COM/BR)
echo ================================================================================
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0validar_cupons_live.ps1"

echo.
echo ================================================================================
echo   VALIDACAO CONCLUIDA!
echo ================================================================================
echo.
echo Pressione qualquer tecla para abrir o Painel com o Mapa de Cupons x SKUs...
pause >nul
start "" "%~dp0Iniciar_Painel_Automatizado.bat"
