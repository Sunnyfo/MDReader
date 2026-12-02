@echo off
REM 彻底退出 MD Reader 常驻服务（关闭后会同时关闭所有已打开的阅读标签对应的后台服务）
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "try{ $r=Invoke-WebRequest -UseBasicParsing 'http://127.0.0.1:18999/api/exit' -TimeoutSec 3 }catch{}"
