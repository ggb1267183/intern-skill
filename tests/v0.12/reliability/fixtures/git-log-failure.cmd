@echo off
if "%~3"=="rev-parse" (
  echo true
  exit /b 0
)
if "%~3"=="branch" (
  echo fixture-branch
  exit /b 0
)
if "%~3"=="status" (
  echo ?? evidence.txt
  exit /b 0
)
if "%~3"=="diff" (
  exit /b 0
)
if "%~3"=="log" (
  exit /b 9
)
exit /b 7
