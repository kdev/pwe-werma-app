@echo off
rem Startet werma-app-server und werma-app-client unter Windows, jeweils in einem eigenen Fenster.
rem
rem   start.bat          Entwicklungsmodus: Server im Watch-Modus, Client ueber Vite
rem   start.bat prod     Server und Client bauen und die Builds starten
rem
rem Beenden: in beiden Fenstern Strg+C. Ob der Server dabei unter Windows die Ampel ausschaltet,
rem ist nicht getestet (unter macOS mit start.sh schon).
rem Umgebungsvariablen: API_URL, CLIENT_PORT, CONFIG_FILE, PUBLIC_API_URL, SESSION_SECRET
rem (siehe README.md, Abschnitt "Umgebungsvariablen").

setlocal EnableExtensions
cd /d "%~dp0"
set "ROOT=%~dp0"

set "MODE=%~1"
if "%MODE%"=="" set "MODE=dev"
if /i not "%MODE%"=="dev" if /i not "%MODE%"=="prod" (
  echo Aufruf: start.bat [dev^|prod]
  exit /b 2
)
if not defined API_URL set "API_URL=http://localhost:3000"
if not defined CLIENT_PORT set "CLIENT_PORT=5173"
set "NODE_MAJOR=26"
set "STARTUP_TIMEOUT_S=120"

rem --- Voraussetzungen ---------------------------------------------------------------------------

where node >nul 2>nul || (
  echo [start] Node.js fehlt ^(benoetigt wird Version %NODE_MAJOR%: https://nodejs.org^).
  exit /b 1
)
where pnpm >nul 2>nul || (
  echo [start] pnpm fehlt ^(Installation: npm install -g pnpm@12^).
  exit /b 1
)
for /f %%v in ('node -p "parseInt(process.versions.node)"') do set "NODE_FOUND=%%v"
if %NODE_FOUND% LSS %NODE_MAJOR% echo [start] Warnung: Node.js %NODE_FOUND% gefunden, das Projekt ist fuer Node.js %NODE_MAJOR% gebaut.

set "NEED_SUBMODULES="
if not exist "server\package.json" set "NEED_SUBMODULES=1"
if not exist "client\package.json" set "NEED_SUBMODULES=1"
if defined NEED_SUBMODULES (
  where git >nul 2>nul || (
    echo [start] git fehlt, die Ordner client\ und server\ sind leer.
    exit /b 1
  )
  echo [start] Lade die Submodule client\ und server\ ...
  git submodule update --init || exit /b 1
)

rem Ohne config.yaml wuerde der Server die Ampel an COM5 suchen. Der Simulator laeuft ueberall.
if not defined CONFIG_FILE if not exist "server\config.yaml" (
  copy /y "config.simulator.yaml" "server\config.yaml" >nul || exit /b 1
  echo [start] server\config.yaml angelegt: Ampel-Simulator, keine echte Ampel noetig.
)

echo [start] Installiere Abhaengigkeiten ...
call pnpm -C server install --frozen-lockfile || exit /b 1
call pnpm -C client install --frozen-lockfile || exit /b 1

if /i "%MODE%"=="prod" (
  echo [start] Baue Server und Client ...
  call pnpm -C server build || exit /b 1
  call pnpm -C client build || exit /b 1
)

rem --- Prozesse ----------------------------------------------------------------------------------

set "SERVER_SCRIPT=start:dev"
if /i "%MODE%"=="prod" set "SERVER_SCRIPT=start:prod"
echo [start] Starte den Server (%SERVER_SCRIPT%) in einem eigenen Fenster ...
start "werma-app-server" /d "%ROOT%server" cmd /k pnpm %SERVER_SCRIPT%

rem Der Client holt beim Start (pnpm dev) das OpenAPI-Dokument vom Server, also erst auf ihn warten.
echo [start] Warte, bis der Server unter %API_URL% antwortet ...
set /a WAITED=0
:wait_for_server
node -e "fetch(process.argv[1]).then((r) => process.exit(r.ok ? 0 : 1), () => process.exit(1))" "%API_URL%/openapi.json" && goto server_ready
if %WAITED% GEQ %STARTUP_TIMEOUT_S% (
  echo [start] Der Server antwortet nach %STARTUP_TIMEOUT_S% s nicht unter %API_URL%.
  echo [start] Die Ursache steht im Fenster "werma-app-server".
  exit /b 1
)
rem ping statt timeout: timeout bricht ab, wenn die Eingabe umgeleitet ist.
ping -n 2 127.0.0.1 >nul
set /a WAITED+=1
goto wait_for_server

:server_ready
echo [start] Starte den Client in einem eigenen Fenster ...
if /i "%MODE%"=="prod" (
  set "PORT=%CLIENT_PORT%"
  start "werma-app-client" /d "%ROOT%client" cmd /k pnpm start
) else (
  start "werma-app-client" /d "%ROOT%client" cmd /k pnpm dev --port %CLIENT_PORT% --strictPort
)

echo.
echo [start] Oberflaeche: http://localhost:%CLIENT_PORT%   API: %API_URL%/api
echo [start] Beenden: in beiden Fenstern Strg+C.
endlocal
