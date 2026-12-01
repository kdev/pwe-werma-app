# Status-Ampel

**Service-Status auf einen Blick:** Eine WERMA-Signalsäule zeigt mit Rot, Gelb und Grün, wie es den
überwachten Diensten geht, geschaltet über Weboberfläche, REST-API, Gatus-Statusseiten oder Webhooks.

Dieses Repository bündelt die beiden Teilprojekte als Git-Submodule und startet sie gemeinsam:

| Ordner    | Repository                                                                  | Aufgabe                                                                 |
| --------- | --------------------------------------------------------------------------- | ----------------------------------------------------------------------- |
| `server/` | [werma-app-server](https://github.com/kdev/werma-app-server) (NestJS)       | spricht seriell mit der Ampel, REST-API, Gatus-Abfrage, Webhooks        |
| `client/` | [werma-app-client](https://github.com/kdev/werma-app-client) (React Router) | Weboberfläche: Ampel schalten, Live-Anzeige, Einstellungen bearbeiten   |

```text
Browser ──► client :5173 ──► server :3000 ──USB, 9600 Baud──► WERMA-Ampel
                                 ▲   │
       CI, Skripte (Webhooks) ───┘   └──► Gatus-Instanzen (HTTP)
```

Der Browser spricht nur mit dem Client. Der Client reicht Anfragen und den Live-Stream an den Server
weiter, deshalb braucht der Server kein CORS.

## Inhalt

- [Idee und Anforderungen](#idee-und-anforderungen)
- [Schnellstart](#schnellstart)
- [Was man damit tun kann](#was-man-damit-tun-kann)
- [Installation und Start](#installation-und-start)
- [Die echte Ampel anschließen](#die-echte-ampel-anschließen)
- [Admin-Passwort einrichten](#admin-passwort-einrichten)
- [Konfiguration](#konfiguration)
- [Betrieb: Zugriff, HTTPS, Docker](#betrieb-zugriff-https-docker)
- [API-Referenz](#api-referenz)
- [Tests und Prüfungen](#tests-und-prüfungen)
- [Fehlersuche](#fehlersuche)
- [Aufbau und Technik](#aufbau-und-technik)
- [Ausblick](#ausblick)
- [KI-Nutzung](#ki-nutzung)

## Idee und Anforderungen

Die Frage dahinter: **Wie sehe ich den Zustand meiner Services, ohne ein Dashboard zu öffnen?**

Eine WERMA-Signalampel lag ungenutzt herum. Daraus wurde die Idee:

- die Ampel per API ansteuerbar machen,
- ein schlichtes Frontend dazu bauen,
- Statusseiten abfragen und ihren Zustand auf der Ampel zeigen.

Der Mehrwert ist ein persönlicher: der Überblick über den Status der Services, die ich betreue. Grün,
Gelb oder Rot, ein Blick auf die Ampel genügt.

Die Anforderungen folgen dem Prinzip KISS („Keep It Simple, Stupid“):

| Anforderung                          | Umsetzung                                                                                     |
| ------------------------------------ | --------------------------------------------------------------------------------------------- |
| simpel zu warten                     | wenige, bekannte Bausteine statt eigener Speziallösungen: NestJS, serialport, React Router, daisyUI |
| Sprachen, die ich kenne              | TypeScript in Server und Client                                                               |
| möglichst Standards nutzen und umsetzen | REST mit OpenAPI-Dokument, Server-Sent Events, YAML-Konfiguration, die API von Gatus, Webhooks nach dem Vorbild von Discord |

## Schnellstart

Voraussetzungen: Node.js 26, pnpm 12 und git. Eine Ampel ist nicht nötig, ohne Konfiguration startet der
Server mit einem eingebauten Simulator.

```bash
git clone --recurse-submodules https://github.com/kdev/pwe-werma-app.git
cd pwe-werma-app
./start.sh            # Windows: start.bat
```

| Adresse                              | Was dort läuft                              |
| ------------------------------------ | ------------------------------------------- |
| <http://localhost:5173>              | Weboberfläche (Client)                      |
| <http://localhost:3000/api>          | Swagger UI der API                          |
| <http://localhost:3000/openapi.json> | OpenAPI-Dokument (auch `/openapi.yaml`)     |

Mit `start.sh` beendet Strg+C beide Prozesse, und der Server schaltet die Ampel dabei aus. `start.bat`
öffnet zwei Fenster, dort in jedem Strg+C. `./start.sh prod` baut beide Projekte und startet die Builds.

Ein kurzer Test, ob der Server antwortet:

```bash
curl http://localhost:3000/signal-tower
# {"green":"off","yellow":"off","red":"off"}
```

## Was man damit tun kann

### Ampel schalten

Jede Farbe kennt vier Modi: `off`, `on`, `blink` und `blink-alternate` (blinkt gegenphasig zu `blink`).
In der Oberfläche gibt es dafür je Farbe eine Button-Gruppe und „Alle ausschalten“. Über die API ändert
man nur die Farben, die man mitschickt ([Details](#post-signal-tower)):

```bash
curl -X POST http://localhost:3000/signal-tower \
  -H 'Content-Type: application/json' \
  -d '{"red": "on", "green": "blink"}'
# {"green":"blink","yellow":"off","red":"on"}
```

### Zustand live verfolgen

Der Server schickt den Zustand bei jeder Änderung als Server-Sent Event, auch wenn sie über ein anderes
Fenster, einen Webhook oder Gatus kam. Die Oberfläche zeigt rechts oben, ob die Live-Verbindung steht
([Details](#get-signal-towerevents)).

```bash
curl -N http://localhost:3000/signal-tower/events
# id: 1
# data: {"green":"off","yellow":"off","red":"off"}
```

### Automatisch nach Gatus-Statusseiten schalten

Der Server fragt eine oder mehrere [Gatus](https://github.com/TwiN/gatus)-Instanzen regelmäßig ab,
berechnet den Anteil erreichbarer Dienste und wählt dazu den passenden Zustand aus der Konfiguration
([Details](#abschnitt-statuspagesgatus)):

```yaml
statusPages:
  gatus:
    instances:
      - name: homelab
        url: https://status.example.com
    thresholds:                     # von oben nach unten, die erste passende gilt
      - { minPercent: 100, state: { green: on } }      # alles erreichbar: Grün
      - { minPercent: 90,  state: { yellow: on } }     # ab 90 %: Gelb
      - { minPercent: 75,  state: { yellow: blink } }  # ab 75 %: Gelb blinkt
      - { minPercent: 0,   state: { red: blink } }     # sonst: Rot blinkt
    onError:                        # eine Instanz ist nicht erreichbar
      state: { red: on, yellow: blink }
```

Schaltet jemand die Ampel von Hand, pausiert die Automatik für `manualPauseMinutes` (Standard 10).

Die Oberfläche zeigt das Ergebnis in einem Kasten über der Ampel: wie viele Dienste erreichbar sind,
welche Schwelle gegriffen hat, wann zuletzt geprüft wurde und bis wann eine Pause läuft. Eine kleine
Ampel daneben zeigt den Zustand, den die Konfiguration für dieses Ergebnis vorsieht.

### Per Webhook schalten

CI-Pipelines, Monitoring oder Skripte lösen vordefinierte Zustände über eine geheime URL aus, ähnlich
wie bei Discord-Webhooks ([Details](#webhook-endpunkt)):

```bash
curl -X POST http://localhost:3000/signal-tower/events/deploy-failed/<token>
```

### Konfiguration im Browser bearbeiten

Nach dem Admin-Login lässt sich unter „Einstellungen“ fast die ganze `config.yaml` bearbeiten: Ampel,
Gatus-Instanzen und Schwellen, Webhooks, Server-Port. Kommentare in der Datei bleiben erhalten, und die
meisten Änderungen gelten sofort. Das Admin-Passwort selbst steht nur in der Datei
([Admin-Passwort einrichten](#admin-passwort-einrichten)).

## Installation und Start

### Voraussetzungen

| Software | Version  | Hinweis                                                                                   |
| -------- | -------- | ----------------------------------------------------------------------------------------- |
| Node.js  | 26       | Mit älteren Versionen geben die Startskripte eine Warnung aus. `mise install` liest `mise.toml` |
| pnpm     | 12       | `npm install -g pnpm@12`                                                                  |
| git      | beliebig | für die Submodule                                                                         |
| Ampel    | optional | WERMA-Signalsäule mit USB-Seriell-Anschluss. Ohne Ampel läuft der Simulator               |

`start.sh` ist unter macOS mit Node.js 26.9, pnpm 12.23 und der dort vorinstallierten Bash 3.2
getestet. `start.bat` ist nicht auf einem Windows-Rechner getestet.

Wurde das Repository ohne `--recurse-submodules` geklont, laden die Skripte die Submodule beim ersten
Start selbst nach.

### Entwicklungs- und Produktionsmodus

| Aufruf                               | Server                                                        | Client                                                                    |
| ------------------------------------ | ------------------------------------------------------------- | ------------------------------------------------------------------------- |
| `./start.sh` / `start.bat`           | `pnpm start:dev`: kompiliert neu bei jeder Änderung in `src/` | `pnpm dev`: Vite mit Hot Reload, nur auf `localhost`                      |
| `./start.sh prod` / `start.bat prod` | `pnpm build`, dann `node dist/main`                           | `pnpm build`, dann `react-router-serve`, auf allen Netzwerkschnittstellen |

In beiden Modi läuft der Client auf Port 5173 (änderbar mit `CLIENT_PORT`) und der Server auf dem Port
aus `config.yaml` (Standard 3000).

### Was die Startskripte tun

`start.sh` (macOS, Linux) und `start.bat` (Windows) arbeiten dieselben Schritte ab:

1. **Prüfen**, ob `node` und `pnpm` vorhanden sind, und warnen, wenn Node.js älter als 26 ist.
2. **Submodule laden** (`git submodule update --init`), falls `client/` oder `server/` leer sind.
3. **`server/config.yaml` anlegen**, falls sie fehlt und `CONFIG_FILE` nicht gesetzt ist. Kopiert wird
   [`config.simulator.yaml`](config.simulator.yaml), die nur `serialPort: simulator` setzt. Eine
   vorhandene Datei bleibt unangetastet.
4. **Abhängigkeiten installieren** mit `pnpm install --frozen-lockfile` in beiden Projekten. Sind sie
   aktuell, dauert das eine Sekunde.
5. **Bauen** (nur `prod`).
6. **Server starten** und warten, bis `$API_URL/openapi.json` antwortet (höchstens 120 s). Stürzt der
   Server dabei ab, etwa wegen einer ungültigen `config.yaml`, bricht `start.sh` sofort ab, auch im
   Watch-Modus. `start.bat` wartet in dem Fall die 120 s ab, die Ursache steht im Server-Fenster.
7. **Client starten.** Im Entwicklungsmodus holt `pnpm dev` dabei das OpenAPI-Dokument des Servers und
   erzeugt daraus die API-Typen des Clients (`pnpm gen:api`), deshalb startet der Client erst nach dem
   Server.

Unterschiede zwischen den Skripten:

|                      | `start.sh`                                                                      | `start.bat`                                                                                     |
| -------------------- | ------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| Ausgabe              | beide Prozesse im selben Terminal                                               | je ein Fenster „werma-app-server“ und „werma-app-client“                                        |
| Beenden              | einmal Strg+C: beendet beide, wartet bis zu 10 s auf das Ausschalten der Ampel  | Strg+C in jedem der beiden Fenster. Ob die Ampel dabei ausgeht, ist unter Windows nicht getestet |
| Ende eines Prozesses | beendet auch den anderen                                                        | das Fenster bleibt mit der Fehlermeldung offen                                                  |

Im Entwicklungsmodus gilt eine Ausnahme: Stürzt der Server nach dem Start ab, etwa nach einer
fehlerhaften Code-Änderung, wartet `nest` auf die nächste Änderung in `server/src/` und startet ihn dann
neu. Die Skripte laufen in der Zeit weiter.

### Ohne Startskript starten

Wer die Prozesse selbst verwalten will, braucht zwei Terminals:

```bash
# Terminal 1: Server
cd server
pnpm install
cp ../config.simulator.yaml config.yaml    # nur beim ersten Mal
pnpm start:dev                             # Build: pnpm build && pnpm start:prod
```

```bash
# Terminal 2: Client, sobald der Server läuft
cd client
pnpm install
pnpm dev                                   # Build: pnpm build && PORT=5173 pnpm start
```

Im Build-Modus unbedingt `PORT` setzen. Sonst sucht `react-router-serve` ab Port 3000 den nächsten freien
Port, und der ist je nach Startreihenfolge ein anderer.

### Submodule aktualisieren

Die Submodule zeigen auf einen festen Commit. Auf den neuesten Stand von `main` beider Repositories:

```bash
git submodule update --remote
git add client server
git commit -m "chore: update submodules"
```

Nach einem `git pull` im Wrapper die Submodule auf die dort hinterlegten Commits setzen:

```bash
git submodule update --init
```

Wer in `client/` oder `server/` selbst entwickelt, arbeitet dort in einem normalen Git-Repository.
`git submodule update` setzt die Submodule auf einen festen Commit ohne Branch. Vor eigenen Commits dort
`git switch main` ausführen.

## Die echte Ampel anschließen

Die Ampel spricht ein einfaches Textprotokoll mit 9600 Baud (siehe
[Serielles Protokoll der Ampel](#serielles-protokoll-der-ampel)). Der Server braucht nur den Namen der
seriellen Schnittstelle.

**1. Schnittstelle finden**

| System  | So findet man sie                                                        | Beispiel                 |
| ------- | ------------------------------------------------------------------------ | ------------------------ |
| Windows | Geräte-Manager → „Anschlüsse (COM & LPT)“                                | `COM5`                   |
| macOS   | `ls /dev/cu.*` vor und nach dem Einstecken                               | `/dev/cu.usbserial-1410` |
| Linux   | `ls /dev/ttyUSB* /dev/ttyACM*`, oder `dmesg \| tail` nach dem Einstecken | `/dev/ttyUSB0`           |

Unter macOS die `cu.*`-Variante nehmen, nicht `tty.*`. Unter Linux braucht der Benutzer Zugriff auf das
Gerät, auf Debian und Ubuntu über die Gruppe `dialout` (`sudo usermod -aG dialout $USER`, danach neu
anmelden).

**2. In `server/config.yaml` eintragen**

```yaml
signalTower:
  serialPort: COM5        # statt "simulator"
```

**3. Server neu starten.** Die Schnittstelle wird nur beim Start gelesen. Auch nach einer Änderung über
die Einstellungsseite ist ein Neustart nötig, die Seite weist darauf hin.

**4. Prüfen**

```bash
curl -X POST http://localhost:3000/signal-tower \
  -H 'Content-Type: application/json' -d '{"green": "on"}'
```

Antwortet der Server mit `502` und `No answer to "WR10000" within 1000 ms`, stimmt die Schnittstelle
nicht oder die Ampel ist nicht verbunden (siehe [Fehlersuche](#fehlersuche)).

Beim Start schaltet der Server die Ampel aus, beim Beenden (Strg+C, `SIGTERM`) ebenfalls.

## Admin-Passwort einrichten

Die Einstellungsseite und die Endpunkte `GET`/`PUT /config` brauchen ein Admin-Passwort. Ohne
`admin.passwordHash` in der `config.yaml` ist die Bearbeitung aus, und der Login antwortet mit `503`.

Der Hash wird mit scrypt erzeugt. Das Passwort braucht mindestens 12 Zeichen. So landet es nicht in der
Shell-Historie:

```bash
cd server
read -s PW && printf '%s' "$PW" | pnpm -s hash-password
# scrypt$32768$8$1$...$...
```

Die Ausgabe kommt in die `config.yaml`:

```yaml
admin:
  passwordHash: scrypt$32768$8$1$...$...
```

Danach den Server neu starten. `admin` lässt sich nur in der Datei ändern, nie über die API. Damit kann
niemand über die Einstellungsseite das Passwort ändern oder die Bearbeitung freischalten.

## Konfiguration

Der Server liest beim Start `config.yaml` aus seinem Arbeitsverzeichnis (`server/`) oder die Datei aus
`CONFIG_FILE`. Jeder Abschnitt ist optional. Eine fehlende Datei bedeutet: alle Standardwerte, also
`serialPort: COM5`, keine Gatus-Abfrage, keine Webhooks, kein Admin-Zugang.

Der Server prüft die Datei streng: Unbekannte Schlüssel, falsche Typen oder verletzte Grenzen brechen den
Start mit einer Meldung ab, die die betroffene Stelle nennt. Eine kommentierte Vorlage mit allen
Abschnitten ist [`server/config.example.yaml`](server/config.example.yaml).

### Wann eine Änderung gilt

| Geändert über                     | Wirkung                                                                                       |
| --------------------------------- | --------------------------------------------------------------------------------------------- |
| Einstellungsseite / `PUT /config` | sofort, außer `server.port`, `signalTower.serialPort` und `signalTower.simulator`: Diese gelten nach einem Neustart |
| Datei von Hand                    | erst nach einem Neustart. Die Einstellungsseite merkt die Änderung und bietet an, neu zu laden |

### Umgebungsvariablen in Werten

`${NAME}` in einem Textwert ersetzt der Server beim Laden durch die Umgebungsvariable `NAME`. Ist sie
nicht gesetzt, startet der Server nicht. Das ist gedacht für Geheimnisse, die nicht in der Datei stehen
sollen:

```yaml
headers:
  Authorization: Basic ${GATUS_WORK_AUTH}
```

`${...}` lässt sich nur in der Datei selbst eintragen, die API lehnt neue Platzhalter ab.

### Lampenzustände

An mehreren Stellen steht ein Lampenzustand. Farben, die fehlen, sind aus:

```yaml
state: { red: blink }                 # Rot blinkt, Gelb und Grün aus
state: { green: on, yellow: blink-alternate }
```

Modi: `off`, `on`, `blink`, `blink-alternate`.

### Abschnitt `server`

| Schlüssel | Standard | Erlaubt  | Neustart |
| --------- | -------- | -------- | -------- |
| `port`    | `3000`   | 0–65535  | ja       |

Wer den Port ändert, muss dem Client die neue Adresse über `API_URL` mitteilen.

### Abschnitt `signalTower`

| Schlüssel               | Standard | Erlaubt                                           | Neustart |
| ----------------------- | -------- | ------------------------------------------------- | -------- |
| `serialPort`            | `COM5`   | Name der Schnittstelle oder `simulator`           | ja       |
| `pollIntervalSeconds`   | `5`      | > 0                                               | nein     |
| `simulator.failure`     | `none`   | `none`, `timeout`, `error`                        | ja       |
| `simulator.failureRate` | `1`      | 0–1, Anteil der Befehle, die fehlschlagen         | ja       |
| `simulator.latencyMs`   | `0`      | ≥ 0                                               | ja       |
| `simulator.echo`        | `false`  | Simulator wiederholt jeden Befehl vor der Antwort | ja       |

Alle `pollIntervalSeconds` liest der Server den tatsächlichen Zustand von der Ampel. Wird die Ampel
außerhalb des Servers geschaltet, sieht die Oberfläche das so spätestens nach diesem Intervall.

Mit den `simulator`-Einstellungen lässt sich Fehlverhalten der Ampel nachstellen, etwa eine Ampel, die
jeden zweiten Befehl nicht beantwortet:

```yaml
signalTower:
  serialPort: simulator
  simulator:
    failure: timeout
    failureRate: 0.5
```

### Abschnitt `statusPages.gatus`

Ohne diesen Abschnitt ist die Gatus-Automatik aus.

| Schlüssel               | Standard | Erlaubt                                                        |
| ----------------------- | -------- | -------------------------------------------------------------- |
| `pollIntervalSeconds`   | `30`     | 5–3600                                                         |
| `requestTimeoutSeconds` | `5`      | > 0 bis 60, je Instanz                                         |
| `manualPauseMinutes`    | `10`     | 0–1440                                                         |
| `instances`             | –        | 1–20 Einträge mit `name` (eindeutig, ≤ 50 Zeichen), `url` (http/https, ohne Zugangsdaten in der URL) und optional `headers` (≤ 10) |
| `thresholds`            | –        | 1–10 Einträge `{ minPercent, state }`, absteigend sortiert, der letzte mit `minPercent: 0` |
| `onError.state`         | –        | Lampenzustand                                                  |
| `allowedHosts`          | –        | optional, nur in der Datei änderbar, siehe unten               |

So entscheidet der Server, alle `pollIntervalSeconds`:

1. Er ruft bei jeder Instanz `GET <url>/api/v1/endpoints/statuses?page=1&pageSize=1` auf und wertet je
   Endpunkt das letzte Ergebnis aus. Endpunkte ohne Ergebnis zählen nicht mit.
2. Er zählt über alle Instanzen zusammen, wie viele Endpunkte erfolgreich waren, und rechnet daraus einen
   Prozentwert.
3. Die erste Schwelle, deren `minPercent` erreicht ist, liefert den Zustand. Ist eine Instanz nicht
   erreichbar (Timeout, HTTP-Fehler, Weiterleitung, kein JSON) oder hat noch kein Endpunkt ein Ergebnis,
   gilt `onError`, auch wenn andere Instanzen geantwortet haben.
4. Weicht der Zustand von der Ampel ab und läuft keine Pause, schaltet er die Ampel um.

Eine manuelle Änderung, per Oberfläche, `POST /signal-tower` oder Webhook, startet die Pause von
`manualPauseMinutes`. Das Umschalten durch Gatus selbst startet keine Pause. [`GET /gatus`](#get-gatus)
zeigt das Ergebnis der letzten Prüfung und das Ende einer laufenden Pause.

Header für geschützte Gatus-Instanzen, etwa Basic Auth:

```yaml
instances:
  - name: work
    url: http://10.0.0.5:8080
    headers:
      Authorization: Basic ${GATUS_WORK_AUTH}
```

`allowedHosts` begrenzt, welche Hosts die Einstellungsseite als neue Instanz-URL annimmt.
`status.example.com` passt genau, `*.lan` auf jeden Host, der auf `.lan` endet. Die Liste steht nur in
der Datei, damit sich die Einschränkung nicht über die Oberfläche aufheben lässt:

```yaml
statusPages:
  gatus:
    allowedHosts: [status.example.com, "*.lan"]
```

### Abschnitt `webhooks`

| Schlüssel        | Erlaubt                                                                                            |
| ---------------- | -------------------------------------------------------------------------------------------------- |
| `events`         | bis zu 50 Einträge, Standard: keine                                                                |
| `events[].name`  | Kleinbuchstaben, Ziffern, `-` und `_`, beginnt mit Buchstabe oder Ziffer, ≤ 50 Zeichen, eindeutig  |
| `events[].token` | 32–128 Zeichen aus `A-Z a-z 0-9 - _`, oder `${VAR}`                                                |
| `events[].state` | Lampenzustand                                                                                      |

```yaml
webhooks:
  events:
    - name: deploy-failed
      token: 3q2-7wEj...            # 32 bis 128 Zeichen
      state: { red: blink }
```

Ein Token erzeugen:

```bash
openssl rand -base64 32 | tr '+/' '-_' | tr -d '='
```

Die Einstellungsseite erzeugt Tokens selbst und zeigt die fertige URL zum Kopieren an. Ein Token aus der
Umgebung muss in einer einzeiligen Schreibweise (`{ ... }`) in Anführungszeichen stehen:
`token: "${DEPLOY_TOKEN}"`.

### Abschnitt `admin`

| Schlüssel      | Erlaubt                                               |
| -------------- | ----------------------------------------------------- |
| `passwordHash` | Ausgabe von `pnpm -s hash-password`, nur in der Datei |

Siehe [Admin-Passwort einrichten](#admin-passwort-einrichten).

### Speichern über die Einstellungsseite

- Sie schreibt nur die Abschnitte `server`, `signalTower`, `statusPages` und `webhooks`. Kommentare,
  Formatierung und `admin` bleiben unverändert.
- Standardwerte, die vorher nicht in der Datei standen, kommen nicht hinzu.
- Die Datei wird atomar ersetzt (über eine temporäre Datei und Umbenennen) und bekommt die Rechte `0600`.
  Die vorherige Fassung liegt danach in `config.yaml.bak`.
- Header-Werte zeigt die Seite nie an. Ein leeres Feld behält den gespeicherten Wert, aber nur solange die
  Instanz-URL auf denselben Server zeigt (Schema, Host, Port). Sonst muss der Wert neu eingegeben werden.
- Die Webhook-Tokens zeigt sie an, damit man die URLs kopieren kann.

### Umgebungsvariablen

| Variable         | Gelesen von             | Standard                        | Zweck                                                                                     |
| ---------------- | ----------------------- | ------------------------------- | ----------------------------------------------------------------------------------------- |
| `CONFIG_FILE`    | Server, Startskripte    | `config.yaml`                   | Pfad zur Konfiguration, relativ zum Arbeitsverzeichnis des Servers. Ist sie gesetzt, legen die Skripte keine Datei an |
| `API_URL`        | Client, Startskripte    | `http://localhost:3000`         | Adresse des Servers aus Sicht des Clients                                                 |
| `PUBLIC_API_URL` | Client                  | Wert von `API_URL`              | Adresse des Servers aus Sicht anderer Systeme, nur für die Webhook-URLs auf der Einstellungsseite (z. B. wenn `API_URL` eine interne Docker-Adresse ist) |
| `SESSION_SECRET` | Client                  | zufällig je Start               | signiert das Login-Cookie. Nötig bei mehreren Client-Instanzen                            |
| `WERMA_API_URL`  | Client (`pnpm gen:api`) | Wert von `API_URL`              | Server, von dem `pnpm gen:api` das OpenAPI-Dokument holt                                  |
| `CLIENT_PORT`    | Startskripte            | `5173`                          | Port des Clients in beiden Modi                                                           |
| `PORT`, `HOST`   | Client (nur Build)      | `3000` bzw. alle Schnittstellen | Port und Adresse von `react-router-serve`. Die Startskripte setzen `PORT` auf `CLIENT_PORT` |

Beispiel: Server auf Port 4000, Client auf 8080.

```bash
# server/config.yaml enthält: server: { port: 4000 }
API_URL=http://localhost:4000 CLIENT_PORT=8080 ./start.sh
```

Admin-Logins halten 8 Stunden und liegen nur im Speicher des Servers. Ein Neustart des Servers meldet
also alle ab, mit oder ohne `SESSION_SECRET`.

## Betrieb: Zugriff, HTTPS, Docker

### Wer was erreichen darf

- **Server:** Die Endpunkte zum Schalten (`/signal-tower`, Webhooks) und `/gatus` brauchen keine
  Anmeldung. Wer den Port des Servers erreicht, kann die Ampel schalten. Nur `/config` und
  `/auth/logout` verlangen einen Login. Den Server deshalb nur im vertrauenswürdigen Netz betreiben, oder
  nur Client und Webhook-Pfad nach außen geben.
- **Client:** Im Entwicklungsmodus nur über `localhost` erreichbar, im Build-Modus auf allen
  Schnittstellen.

### HTTPS

Für den Betrieb über das Netz sollten Client und Server hinter einem Reverse Proxy mit HTTPS laufen:

- Das Admin-Passwort und das Login-Cookie gehen sonst im Klartext übers Netz. Die Login-Seite warnt, wenn
  sie nicht über HTTPS und nicht über `localhost` aufgerufen wird.
- Webhook-Tokens stehen in der URL. Viele Reverse Proxies schreiben URLs in ihre Access-Logs.
- Der Proxy muss `Host` und `X-Forwarded-Proto` an den Client weitergeben. Lehnt der Client Formulare
  trotzdem mit „origin does not match“ ab, die öffentliche Adresse unter `allowedActionOrigins` in
  `client/react-router.config.ts` eintragen.

### Docker

Beide Teilprojekte haben ein `Dockerfile`. Die CI des Servers baut bei jedem Push auf `main` das Image
`ghcr.io/kdev/werma-app-server`. Die Startskripte nutzen Docker nicht. Die folgenden Befehle sind aus
den Dockerfiles und der README des Servers abgeleitet und nicht ausgeführt worden.

```bash
docker build -t werma-app-server server
docker run --rm -p 3000:3000 \
  -v "$PWD/server-config:/app/config" \
  --device /dev/ttyUSB0 \
  werma-app-server
```

- Der Container liest `config.yaml` aus `/app/config`. Dort ein **Verzeichnis** einbinden, keine einzelne
  Datei: Die Einstellungsseite ersetzt die Datei durch Umbenennen, das scheitert an einer einzeln
  eingebundenen Datei. Das Verzeichnis muss dem Benutzer mit der UID 1000 (`node`) gehören.
- `--device` reicht unter Linux die serielle Schnittstelle der Ampel in den Container. In der
  `config.yaml` steht dann derselbe Pfad, hier `/dev/ttyUSB0`.
- Den Passwort-Hash im Container erzeugen:
  `printf '%s' "$PW" | docker run -i --rm werma-app-server node /app/dist/auth/password-hash.js`

Der Client läuft im Container auf Port 3000 und braucht `API_URL` mit der Adresse des Servers im
Docker-Netz, dazu `PUBLIC_API_URL` für die Webhook-URLs:

```bash
docker build -t werma-app-client client
docker run --rm -p 8080:3000 \
  -e API_URL=http://werma-server:3000 \
  -e PUBLIC_API_URL=https://ampel.example.com \
  werma-app-client
```

## API-Referenz

Die REST-API des `werma-app-server`. Alle Beispiele gehen von `http://localhost:3000` aus (`server.port`
in der `config.yaml`). Anfragen und Antworten sind JSON, außer dem Live-Stream.

Der laufende Server beschreibt sich selbst: `/api` ist eine Swagger UI zum Ausprobieren,
`/openapi.json` (auch `/openapi.yaml`) das OpenAPI-3-Dokument. Es entsteht aus denselben Zod-Schemas,
mit denen der Server Anfragen prüft, und stimmt also immer mit dem Verhalten überein. Der Client erzeugt
daraus seine TypeScript-Typen (`pnpm gen:api`).

### Überblick

| Methode   | Pfad                                   | Login            | Zweck                                   | Statuscodes        |
| --------- | -------------------------------------- | ---------------- | --------------------------------------- | ------------------ |
| `GET`     | `/signal-tower`                        | –                | aktueller Zustand                       | 200                |
| `POST`    | `/signal-tower`                        | –                | Farben schalten                         | 201, 400, 502      |
| `OPTIONS` | `/signal-tower`                        | –                | mögliche Farben und Modi                | 200                |
| `GET`     | `/signal-tower/events`                 | –                | Live-Stream des Zustands (SSE)          | 200                |
| `POST`    | `/signal-tower/events/{name}/{token}`  | Token in der URL | Webhook-Event auslösen                  | 200, 404, 502      |
| `GET`     | `/gatus`                               | –                | Ergebnis der letzten Gatus-Prüfung      | 200                |
| `POST`    | `/auth/login`                          | –                | Admin-Login                             | 200, 401, 429, 503 |
| `POST`    | `/auth/logout`                         | ja               | Login beenden                           | 204, 401           |
| `GET`     | `/config`                              | ja               | bearbeitbare Konfiguration lesen        | 200, 401           |
| `PUT`     | `/config`                              | ja               | Konfiguration speichern                 | 200, 400, 401, 409 |

Nur `/config` und `/auth/logout` verlangen einen Login. Schalten kann jeder, der den Server erreicht
(siehe [Wer was erreichen darf](#wer-was-erreichen-darf)).

### Grundbegriffe

#### Farben, Modi und Zustand

| Farben (`Color`)          | Modi (`Mode`)                                                           |
| ------------------------- | ----------------------------------------------------------------------- |
| `red`, `yellow`, `green`  | `off`, `on`, `blink`, `blink-alternate` (blinkt gegenphasig zu `blink`) |

Ein **Zustand** (`SignalTowerState`) nennt immer alle drei Farben:

```json
{ "green": "blink", "yellow": "off", "red": "on" }
```

Eine **Änderung** (`Changes`) nennt nur die Farben, die sich ändern sollen, mindestens eine. Unbekannte
Farben oder Modi lehnt der Server mit `400` ab.

```json
{ "red": "off" }
```

#### Fehlerformat

Fehler haben das Format von NestJS. `message` ist ein Text oder bei Prüffehlern eine Liste:

```bash
curl -X POST http://localhost:3000/signal-tower \
  -H 'Content-Type: application/json' -d '{"red": "flash"}'
```

```json
{
  "message": ["red: Invalid option: expected one of \"off\"|\"on\"|\"blink\"|\"blink-alternate\""],
  "error": "Bad Request",
  "statusCode": 400
}
```

#### Login-Token

Geschützte Endpunkte erwarten das Token aus [`POST /auth/login`](#post-authlogin) im Header:

```http
Authorization: Bearer h720XSrdPHhA3k3n2RbQhPKDA9K4haRA95Ax_m_9Pm8
```

Fehlt es oder ist es abgelaufen, antwortet der Server mit `401` und `"Login required"`.

### Ampel-Endpunkte

#### GET /signal-tower

Liefert den Zustand, den der Server zuletzt geschrieben oder von der Ampel gelesen hat.

```bash
curl http://localhost:3000/signal-tower
```

```json
{ "green": "off", "yellow": "off", "red": "off" }
```

#### POST /signal-tower

Schaltet die genannten Farben, die übrigen bleiben, wie sie sind. Die Antwort ist der neue Zustand mit
Status `201`.

```bash
curl -X POST http://localhost:3000/signal-tower \
  -H 'Content-Type: application/json' \
  -d '{"red": "on", "green": "blink"}'
```

```json
{ "green": "blink", "yellow": "off", "red": "on" }
```

Ablauf:

1. Der Server setzt die Änderung mit dem aktuellen Zustand zusammen und schickt den vollständigen Befehl
   an die Ampel.
2. Er wartet bis zu 1 Sekunde auf `OK`. Erst dann übernimmt er den Zustand und meldet ihn im
   [Live-Stream](#get-signal-towerevents).
3. Antwortet die Ampel nicht oder mit einem Fehler, kommt `502` und der Zustand bleibt unverändert.

```json
{ "message": "No answer to \"WR10000\" within 1000 ms", "error": "Bad Gateway", "statusCode": 502 }
```

Jede Schaltung über diesen Endpunkt zählt als manuelle Änderung und pausiert die
[Gatus-Automatik](#abschnitt-statuspagesgatus) für `manualPauseMinutes`.

| Status | Bedeutung                                                 |
| ------ | --------------------------------------------------------- |
| 201    | geschaltet, Antwort ist der neue Zustand                  |
| 400    | leerer Body, unbekannte Farbe oder unbekannter Modus      |
| 502    | die Ampel hat den Befehl abgelehnt oder nicht beantwortet |

#### OPTIONS /signal-tower

Nennt die Farben und Modi, die der Server kennt. Der Client baut seine Bedienelemente daraus, statt
sie fest einzuprogrammieren.

```bash
curl -X OPTIONS http://localhost:3000/signal-tower
```

```json
{ "colors": ["red", "yellow", "green"], "modes": ["off", "on", "blink", "blink-alternate"] }
```

Der Header `Allow: GET, POST, OPTIONS` ist gesetzt.

#### GET /signal-tower/events

Ein Stream von Server-Sent Events (`text/event-stream`). Direkt nach dem Verbinden kommt der aktuelle
Zustand, danach bei jeder tatsächlichen Änderung der neue, egal woher sie kommt: `POST`, Webhook, Gatus
oder eine von der Ampel gelesene Abweichung. `data` ist immer der vollständige Zustand.

```bash
curl -N http://localhost:3000/signal-tower/events
```

```text
id: 1
data: {"green":"blink","yellow":"off","red":"on"}

id: 2
data: {"green":"blink","yellow":"blink-alternate","red":"on"}
```

Eine abgelehnte Schaltung (`502`) erzeugt kein Event. Beim Beenden des Servers endet der Stream.

Der Server sendet keine CORS-Header. Im Browser verbindet man sich deshalb über die gleichnamige Route
des Clients, der den Stream durchreicht:

```js
// auf einer Seite des Clients, z. B. in der Browser-Konsole unter http://localhost:5173
const events = new EventSource("/events");
events.onmessage = (event) => console.log(JSON.parse(event.data));
```

### Webhook-Endpunkt

#### POST /signal-tower/events/{name}/{token}

Schaltet die Ampel auf den Zustand des Events `name` aus `webhooks.events` in der `config.yaml`. Farben,
die das Event nicht nennt, gehen aus. Events legt man in der `config.yaml` oder auf der
Einstellungsseite an (siehe [Abschnitt `webhooks`](#abschnitt-webhooks)).

```yaml
webhooks:
  events:
    - name: deploy-failed
      token: bm6c8DgbncYECFrf9Lzk0BQHJexZjN_1wDcYtSSLttA
      state: { red: blink }
```

```bash
curl -X POST http://localhost:3000/signal-tower/events/deploy-failed/bm6c8DgbncYECFrf9Lzk0BQHJexZjN_1wDcYtSSLttA
```

```json
{ "green": "off", "yellow": "off", "red": "blink" }
```

- Der Body wird ignoriert. Absender, die ein eigenes JSON mitschicken (GitHub, Gatus, Discord-kompatible
  Dienste), funktionieren ohne Anpassung.
- Ein unbekanntes Event und ein falsches Token ergeben beide `404` mit `"Unknown event or wrong token"`.
  So lassen sich Event-Namen ohne Token nicht erraten. Nur `POST` ist erlaubt.
- Ein Webhook zählt als manuelle Änderung: Gatus pausiert danach für `manualPauseMinutes`.
- `502`, wenn die Ampel den Befehl nicht annimmt.

Beispiel: ein Schritt in GitHub Actions, der bei einem fehlgeschlagenen Job die Ampel rot blinken lässt.

```yaml
- name: Ampel auf Rot
  if: failure()
  run: curl -fsS -X POST "${{ vars.AMPEL_URL }}/signal-tower/events/deploy-failed/${{ secrets.AMPEL_TOKEN }}"
```

### Gatus-Endpunkt

#### GET /gatus

Das Ergebnis der letzten Prüfung der Gatus-Instanzen. Wie der Server prüft und entscheidet, steht unter
[Abschnitt `statusPages.gatus`](#abschnitt-statuspagesgatus).

```bash
curl http://localhost:3000/gatus
```

```json
{
  "enabled": true,
  "lastCheck": "2026-12-01T22:22:07.132Z",
  "up": 3,
  "total": 4,
  "percent": 75,
  "matched": 75,
  "state": { "red": "off", "yellow": "blink", "green": "off" },
  "errors": [],
  "pausedUntil": null
}
```

| Feld          | Bedeutung                                                                                           |
| ------------- | --------------------------------------------------------------------------------------------------- |
| `enabled`     | `false`, wenn die `config.yaml` keinen Abschnitt `statusPages.gatus` hat. Alle anderen Felder sind dann leer |
| `lastCheck`   | Zeitpunkt der letzten Prüfung, `null` davor                                                         |
| `up`, `total` | erfolgreiche und gezählte Endpunkte über alle Instanzen                                             |
| `percent`     | `up / total` in Prozent, `null` wenn kein Endpunkt ein Ergebnis hat                                 |
| `matched`     | `minPercent` der passenden Schwelle oder `"error"`, wenn `onError` gilt                             |
| `state`       | Zustand, den die Konfiguration für dieses Ergebnis vorsieht, immer mit allen drei Farben. Während einer Pause kann die Ampel davon abweichen |
| `errors`      | Fehler je Instanz, z. B. `"work: HTTP 401"` oder `"work: fetch failed"` (nicht erreichbar)          |
| `pausedUntil` | Ende der Pause nach einer manuellen Änderung, sonst `null`                                          |

### Anmelde-Endpunkte

#### POST /auth/login

Prüft das Admin-Passwort gegen `admin.passwordHash` und gibt ein Token zurück, das 8 Stunden gilt.

```bash
curl -X POST http://localhost:3000/auth/login \
  -H 'Content-Type: application/json' -d '{"password": "mein-langes-passwort"}'
```

```json
{ "token": "h720XSrdPHhA3k3n2RbQhPKDA9K4haRA95Ax_m_9Pm8", "expiresAt": "2026-12-02T06:21:55.531Z" }
```

| Status | Bedeutung                                                                                        |
| ------ | ------------------------------------------------------------------------------------------------ |
| 200    | angemeldet                                                                                       |
| 401    | falsches Passwort                                                                                |
| 429    | gesperrt: nach 5 Fehlversuchen in 15 Minuten zuerst 30 s, mit jedem weiteren doppelt so lange, höchstens 15 Minuten. Auch während eine andere Prüfung läuft |
| 503    | `config.yaml` hat kein `admin.passwordHash`, die Bearbeitung ist aus                             |

Tokens liegen nur im Speicher. Ein Neustart des Servers beendet alle Logins. Es gibt höchstens 50
gleichzeitige Logins, ein neuer verdrängt den ältesten.

#### POST /auth/logout

Beendet den Login des mitgeschickten Tokens. Antwort `204` ohne Body.

```bash
curl -X POST http://localhost:3000/auth/logout -H "Authorization: Bearer $TOKEN"
```

### Konfigurations-Endpunkte

Diese Endpunkte stehen hinter der Einstellungsseite des Clients. Sie lesen und schreiben die
`config.yaml`, mit zwei Ausnahmen, die nur in der Datei stehen (`fileOnly`): `admin` und
`statusPages.gatus.allowedHosts`. Diese Liste ist im Code festgelegt, nicht in der Konfiguration, damit
sich die Konfiguration nicht selbst freischalten kann.

#### GET /config

```bash
curl http://localhost:3000/config -H "Authorization: Bearer $TOKEN"
```

```json
{
  "version": "bd062ea8754bc2c710d0d64d9bc3d2db9c125440098b41453ef459cc51733f89",
  "config": {
    "server": { "port": 3000 },
    "signalTower": {
      "serialPort": "simulator",
      "pollIntervalSeconds": 5,
      "simulator": { "failure": "none", "failureRate": 1, "latencyMs": 0, "echo": false }
    },
    "statusPages": {
      "gatus": {
        "pollIntervalSeconds": 30,
        "requestTimeoutSeconds": 5,
        "manualPauseMinutes": 10,
        "instances": [
          {
            "name": "work",
            "url": "http://10.0.0.5:8080",
            "headers": [{ "name": "Authorization", "fromEnv": true }]
          }
        ],
        "thresholds": [
          { "minPercent": 100, "state": { "green": "on" } },
          { "minPercent": 0, "state": { "red": "blink" } }
        ],
        "onError": { "state": { "red": "on", "yellow": "blink" } }
      }
    },
    "webhooks": { "events": [] }
  },
  "fileOnly": ["admin", "statusPages.gatus.allowedHosts"],
  "pendingRestart": []
}
```

| Feld             | Bedeutung                                                                                          |
| ---------------- | -------------------------------------------------------------------------------------------------- |
| `version`        | SHA-256 der Datei. Bei `PUT` zurückschicken, ändert sich mit jeder Änderung der Datei              |
| `config`         | die bearbeitbaren Abschnitte, fehlende Werte mit Standardwerten aufgefüllt. `statusPages.gatus` ist `null`, wenn die Gatus-Automatik aus ist |
| `…headers`       | nur Name und ob der Wert aus einer Umgebungsvariable kommt (`fromEnv`). Header-Werte gibt die API nie heraus |
| `webhooks`       | mit den Tokens, damit die Einstellungsseite die URLs anzeigen kann                                 |
| `fileOnly`       | Einstellungen, die die API weder liefert noch annimmt                                              |
| `pendingRestart` | gespeicherte Einstellungen, die erst nach einem Neustart gelten, z. B. `"signalTower.serialPort"`  |

#### PUT /config

Ersetzt die bearbeitbare Konfiguration. Der Body enthält die `version` aus dem letzten `GET` und immer
alle vier Abschnitte. `statusPages.gatus: null` entfernt den Gatus-Abschnitt und schaltet die
Automatik aus. Die Antwort hat dasselbe Format wie `GET /config`.

Header sehen beim Schreiben anders aus als beim Lesen: `{ "name", "value" }`. Ohne `value` behält der
Server den gespeicherten Wert. Das klappt nur, solange die Instanz auf denselben Server zeigt (Schema,
Host und Port der URL). Wird eine Instanz umbenannt, nennt `previousName` den alten Namen, damit ihre
Header-Werte erhalten bleiben. Die Antwort von `GET` lässt sich deshalb nicht unverändert zurückschicken:
Ein Header mit `fromEnv` ergibt `400` (`Unrecognized key: "fromEnv"`).

Ein vollständiger Ablauf mit `curl` und `jq`, der das Abfrageintervall der Ampel ändert und alle
gespeicherten Header-Werte behält:

```bash
B=http://localhost:3000
TOKEN=$(curl -s -X POST $B/auth/login -H 'Content-Type: application/json' \
  -d '{"password": "mein-langes-passwort"}' | jq -r .token)

curl -s $B/config -H "Authorization: Bearer $TOKEN" \
  | jq '{version, config: (.config
      | .signalTower.pollIntervalSeconds = 10
      | (.statusPages.gatus.instances[]?.headers) |= map({name}))}' \
  | curl -s -X PUT $B/config -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/json' -d @-
```

Was beim Speichern passiert:

- Der Server prüft die neue Konfiguration nach denselben Regeln wie beim Start. Erst wenn alles gültig
  ist, schreibt er die Datei.
- Kommentare, Formatierung und `fileOnly`-Einstellungen bleiben erhalten. Standardwerte, die nicht in der
  Datei standen, schreibt er nicht hinein.
- Er ersetzt die Datei atomar mit den Rechten `0600` und legt die vorherige Fassung als `config.yaml.bak`
  ab.
- Gatus-Automatik, Webhooks und Abfrageintervall übernehmen die neuen Werte sofort. `server.port`,
  `signalTower.serialPort` und `signalTower.simulator` gelten erst nach einem Neustart und stehen bis
  dahin in `pendingRestart`.

| Status | Bedeutung                                                                                             |
| ------ | ----------------------------------------------------------------------------------------------------- |
| 200    | gespeichert                                                                                           |
| 400    | ungültige Konfiguration, ein Header ohne gespeicherten Wert, ein neuer `${…}`-Platzhalter, eine URL außerhalb von `allowedHosts`, ein mitgeschicktes `fileOnly`-Feld. `message` listet alle Fehler mit Pfad |
| 401    | nicht angemeldet                                                                                      |
| 409    | die Datei wurde seit dem `GET` geändert (von Hand oder in einem anderen Fenster). Neu laden und erneut speichern |

Beispiel für `400`:

```json
{
  "message": ["webhooks.events.0.token: \"${\" is not allowed here, environment variables can only be set in config.yaml"],
  "error": "Bad Request",
  "statusCode": 400
}
```

### Routen des Clients

Der Client (Standard: `http://localhost:5173`) ist eine Weboberfläche, hat aber zwei Routen, die auch
für Skripte im Browser nützlich sind. Alle Anfragen an den Server stellt der Client serverseitig, der
Browser spricht nur mit dem Client.

| Pfad        | Methode   | Inhalt                                                                                           |
| ----------- | --------- | ------------------------------------------------------------------------------------------------ |
| `/`         | GET, POST | Ampel mit Steuerung und Gatus-Kasten. Das Formular schickt `red=on` usw. an den Server weiter    |
| `/events`   | GET       | reicht `GET /signal-tower/events` durch. `502`, wenn der Server nicht erreichbar ist             |
| `/gatus`    | GET       | reicht `GET /gatus` durch, `null` wenn der Server nicht erreichbar ist                           |
| `/settings` | GET, POST | Einstellungsseite, leitet ohne Login zu `/login` um                                              |
| `/login`    | GET, POST | Admin-Login. Das Token des Servers liegt danach in einem `HttpOnly`-Cookie mit `SameSite=Strict` |
| `/logout`   | POST      | beendet den Login beim Server und löscht das Cookie                                              |

`/login`, `/logout` und `/settings` lehnen Formulare von fremden Seiten mit `403` ab.

### Verhalten im Detail

| Situation                 | Verhalten                                                                                         |
| ------------------------- | ------------------------------------------------------------------------------------------------- |
| Server startet            | schaltet die Ampel aus und beginnt, sie alle `pollIntervalSeconds` abzufragen                     |
| mehrere Anfragen zugleich | Befehle an die Ampel laufen strikt nacheinander. Jeder wartet bis zu 1 s auf eine Antwort         |
| Abfrage der Ampel         | liest den echten Zustand (`RD`) und übernimmt ihn. Wartet gerade ein Befehl, fällt diese Abfrage aus. Fehler stehen einmal im Log, bis die Ampel wieder antwortet |
| manuelle Änderung         | `POST /signal-tower` und Webhooks starten die Gatus-Pause                                         |
| automatische Änderung     | Gatus schaltet nur, wenn keine Pause läuft und der Zielzustand abweicht. Das startet keine Pause  |
| Server wird beendet       | schaltet die Ampel aus, beendet offene Live-Streams und schließt die Schnittstelle                |

### Serielles Protokoll der Ampel

Für alle, die die Ampel ohne den Server ansprechen oder den Server erweitern wollen. Umgesetzt in
[`server/src/signal-tower/werma-protocol.ts`](server/src/signal-tower/werma-protocol.ts), nachgebildet
in `device-simulator.ts`.

- 9600 Baud, Befehle enden mit `\r\n`, Antworten mit einem Zeilenumbruch.
- Jede Farbe hat eine Ziffer: `0` aus, `1` an, `2` blinken, `3` gegenphasig blinken.

| Befehl          | Bedeutung                                                      | Antwort                                              |
| --------------- | -------------------------------------------------------------- | ---------------------------------------------------- |
| `WR<g><y><r>00` | Zustand setzen, Reihenfolge Grün, Gelb, Rot, danach immer `00` | `OK`, sonst eine Zeile mit `error`                   |
| `RD`            | Zustand lesen                                                  | fünf Ziffern in derselben Reihenfolge, z. B. `10200` |

Beispiel: `WR10200` schaltet Grün an, Gelb aus und lässt Rot blinken.

| `WR`            | `1`     | `0`      | `2`        | `00`          | `\r\n`       |
| --------------- | ------- | -------- | ---------- | ------------- | ------------ |
| Befehl (Write)  | Grün an | Gelb aus | Rot blinkt | fest, immer `00` | Zeilenende |

```text
→ WR10200\r\n
← OK
→ RD\r\n
← 10200
```

Lehnt die Ampel einen Befehl ab, gibt die API `502` mit `Device rejected the command: <Antwort>` zurück.

## Tests und Prüfungen

```bash
pnpm -C server test          # Unit-Tests (Vitest)
pnpm -C server test:e2e      # API-Tests gegen die ganze App mit simulierter Ampel
pnpm -C server lint          # oxlint
pnpm -C server typecheck
pnpm -C client typecheck
```

Stand 01.12.2026 sind das 185 Unit-Tests in 15 Dateien und 32 E2E-Tests der API, alle mit Vitest. Statt
der echten Ampel nutzen die Tests den Geräte-Simulator. Die E2E-Tests ignorieren eine vorhandene
`config.yaml`.

Automatisch geprüft wird so:

| Repository | Werkzeug       | Was passiert                                                                                   |
| ---------- | -------------- | ---------------------------------------------------------------------------------------------- |
| Server     | GitHub Actions | bei jedem Push auf `main` und jedem Pull Request: Lint, Typecheck, Unit- und E2E-Tests, Build. Bei einem Push auf `main` geht das Docker-Image nach `ghcr.io` |
| Client     | Dependabot     | jeden Montag Pull Requests für neue Versionen der npm-Pakete und des Docker-Basis-Images        |

## Fehlersuche

| Symptom                                                              | Ursache und Lösung                                                                                         |
| -------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| `502` mit `No answer to "WR…" within 1000 ms`                        | Die Ampel antwortet nicht: falsche Schnittstelle, Kabel, fehlende Rechte (Linux: `dialout`). `serialPort` prüfen und den Server neu starten |
| Server-Log `ERROR [SerialPort] …: Error: … cannot open …`            | Die Schnittstelle gibt es nicht. Ohne `config.yaml` sucht der Server `COM5`                                 |
| Start bricht ab mit `Invalid config.yaml:`                           | Die Meldung nennt Schlüssel und Regel. Häufig: Tippfehler im Schlüssel, Schwellen nicht absteigend, letzte Schwelle nicht `0` |
| Start bricht ab mit `Environment variable X is not set`              | Ein `${X}` in der `config.yaml`, aber `X` ist nicht gesetzt                                                 |
| Login: „Die Bearbeitung ist ausgeschaltet …“ (`503`)                 | `admin.passwordHash` fehlt, siehe [Admin-Passwort einrichten](#admin-passwort-einrichten)                   |
| Login: „Zu viele Versuche“ (`429`)                                   | Nach 5 falschen Passwörtern in 15 Minuten ist der Login gesperrt, zuerst 30 s, mit jedem weiteren Fehlversuch doppelt so lange, höchstens 15 Minuten |
| Einstellungsseite schickt zum Login zurück                           | Der Login ist abgelaufen (8 Stunden) oder der Server wurde neu gestartet                                    |
| Oberfläche zeigt „Getrennt“ oder „werma-app-server is not reachable“ | Server läuft nicht, oder `API_URL` zeigt auf die falsche Adresse                                           |
| Client beendet sich mit `Port 5173 is already in use`                | Ein anderer Prozess nutzt den Port. `CLIENT_PORT=5174 ./start.sh`                                           |
| Startskript wartet 120 s und bricht ab                               | Der Server läuft auf einem anderen Port als `API_URL` sagt (`server.port` in der `config.yaml`). Bei `start.bat` auch: Der Server ist beim Start abgestürzt, die Ursache steht im Fenster „werma-app-server“ |
| `pnpm install --frozen-lockfile` schlägt fehl                        | `package.json` und `pnpm-lock.yaml` passen nicht zusammen, meist nach einer Änderung von Hand in einem Submodul. `pnpm install` im Submodul ausführen |
| Gatus-Kasten zeigt einen Fehler                                      | `GET http://localhost:3000/gatus` nennt im Feld `errors` die Instanz und den Grund                         |

## Aufbau und Technik

### Ordner

```text
pwe-werma-app/
├── client/                  Submodul werma-app-client
├── server/                  Submodul werma-app-server
├── config.simulator.yaml    Vorlage für server/config.yaml beim ersten Start
├── start.sh                 Start unter macOS und Linux
├── start.bat                Start unter Windows
└── mise.toml                pinnt Node.js 26 für mise
```

### Technologien

Wenige, bekannte Bausteine statt eigener Speziallösungen:

| Teil   | Bausteine                                                                                      |
| ------ | ---------------------------------------------------------------------------------------------- |
| Server | NestJS 12 für die API, serialport für die Ansteuerung der Ampel, Zod (Validierung und OpenAPI-Schema), yaml, Vitest |
| Client | React Router 8 für die Web-App (mit Server-Rendering), React 19, daisyUI 5 als UI-Komponenten auf Tailwind CSS 4, Vite 8 |
| Typen  | Zod, OpenAPI, openapi-typescript, openapi-fetch (siehe nächster Abschnitt)                     |
| CI     | GitHub Actions, Dependabot (siehe [Tests und Prüfungen](#tests-und-prüfungen))                 |

### Typen zwischen Server und Client

Es gibt ein Schema im Server, die Typen im Client werden daraus erzeugt:

```text
Server                                                      Client
Zod-Schemas ──► /openapi.json ──► pnpm gen:api ──► api.d.ts ──► openapi-fetch
Typen und       OpenAPI-          openapi-          Typen       typisierte
Validierung     Dokument          typescript                    API-Aufrufe
```

Im Server prüft dasselbe Schema die Anfragen und beschreibt sie im OpenAPI-Dokument:

```ts
// server/src/signal-tower/signal-tower.types.ts
export const ModeSchema = z
  .enum(['off', 'on', 'blink', 'blink-alternate'])
  .meta({ id: 'Mode' });
```

Im Client ist jeder Aufruf damit typisiert: Pfad, Body und Antwort kommen aus `api.d.ts`.

```ts
// client/app/lib/signal-tower.server.ts
export async function update(changes: Changes): Promise<SignalTowerState> {
  return unwrap(await api.POST("/signal-tower", { body: changes }));
}
```

Bekommt der Server eine neue Farbe oder einen neuen Modus, meldet der Typecheck des Clients nach
`pnpm gen:api` jede Stelle, die das noch nicht kennt. Die Grenzen der Formulare auf der Einstellungsseite
(Minimum, Maximum, Länge, Anzahl) liest der Client zur Laufzeit aus derselben `openapi.json`, statt sie zu
kopieren.

## Ausblick

| Idee              | Worum es geht                                                                                       |
| ----------------- | --------------------------------------------------------------------------------------------------- |
| Mehr Quellen      | weitere Statusseiten und Quellen, z. B. GitHub CI. Offene Frage: Wie erkennt man an der Ampel, welche Quelle sie geschaltet hat? |
| Push-Notifications | Benachrichtigungen, wenn ich am PC online bin. Sie könnten auch zeigen, von welcher Quelle ein Zustand kommt |
| Feinschliff       | kleinere Bugs und Nit-Picks beheben                                                                 |

## KI-Nutzung

Das Projekt ist mit Agentic Coding entstanden: Ein KI-Agent erstellt Plan und Code, ich gebe Ziel und
Richtung vor und prüfe die Ergebnisse.

| Schritt | Wer | Was                                                     |
| ------- | --- | ------------------------------------------------------- |
| 1       | Ich | Idee und Anforderungen ausformulieren                   |
| 2       | KI  | Plan erstellen                                          |
| 3       | Ich | Plan lesen und korrigieren                              |
| 4       | KI  | Plan implementieren                                     |
| 5       | Ich | Feedback-Loop: Rückmeldung an die KI, weiter bei Schritt 4 |

Nach Änderungen an der API teste ich zusätzlich von Hand. Dazu kommen die automatischen Tests und die CI
aus [Tests und Prüfungen](#tests-und-prüfungen).

### Reflexion

- **Stärke:** Die KI kann viele Aufgaben übernehmen und bei sauber definierten Anforderungen auch
  größere Teile am Stück programmieren.
- **Voraussetzung:** Ohne eigenes Wissen in NestJS und React könnte ich den Code nicht überprüfen. Erst
  dieses Wissen macht die Prüfung möglich.
- **Kehrseite:** Der Lerneffekt ist geringer. Das Ergebnis einer KI-Antwort fühlt sich häufig fremd an.

Auch diese README und die Startskripte sind mit einem KI-Agenten entstanden. Die Beispiele darin sind
gegen den laufenden Server mit Ampel-Simulator ausgeführt worden.
