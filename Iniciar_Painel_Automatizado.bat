@echo off
chcp 65001 >nul
title Painel de Disparos LG — Modo Automacao
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0servidor_painel_lg.ps1"
