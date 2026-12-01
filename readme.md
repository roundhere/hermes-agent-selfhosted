# Hermes Agent — Self-hosted AI Agent mit lokalem LLM

> Ein autonomer Agent mit Tool-Calling, erreichbar per Telegram, komplett auf eigener Hardware. Kein Cloud-LLM, keine API-Kosten, eigene Kontrolle darüber, was der Agent ausführen darf.

Dieses Projekt ist ein **selbst betriebenes, gehärtetes Deployment** des Open-Source-Frameworks [Hermes Agent von Nous Research](https://github.com/NousResearch/hermes-agent). Mit einem lokalen Modell über Ollama angebunden.

Das Framework liefert die Agent-Schleife, die Tools und die Gateways. Dieses Projekt umfasst alles drumherum: Container-Setup und Härtung, die Anbindung und Abstimmung lokaler Modelle, die Sicherheits- und Freigabe-Policies, autonome Cronjobs, den Betrieb und die Fehlersuche.

---

## Inhalt

- [Warum dieses Projekt](#warum-dieses-projekt)
- [Architektur](#architektur)
- [Sicherheitskonzept](#sicherheitskonzept)
- [Lokale Modelle](#lokale-modelle)
- [Was der Agent kann](#was-der-agent-kann)
- [Beispiel: autonomer Cronjob](#beispiel-autonomer-cronjob)
- [Setup](#setup)
- [Betrieb & Troubleshooting](#betrieb--troubleshooting)
- [Grenzen & nächste Schritte](#grenzen--nächste-schritte)

---

## Warum dieses Projekt

Agentische Plattformen wie Microsoft Copilot Studio oder Azure AI Foundry Agents folgen alle demselben Muster:
1. Ein **Gateway** nimmt Anfragen entgegen.
2. Ein **LLM** entscheidet, welche Aktion nötig ist.
3. Eine **kontrollierte Ausführungsschicht** führt sie aus, mit klar begrenzten Rechten.

Ziel ist, dieses Muster nicht nur zu konfigurieren, sondern selbst zu betreiben. Dazu gehört zu verstehen, wo bei einem Agenten mit Tool-Zugriff die echten Risiken liegen und welche Kompromisse lokale Modelle mit sich bringen.

| Hermes Agent (dieses Setup) | Entsprechung in Copilot Studio / Azure AI Foundry |
|---|---|
| Telegram-Gateway | Channel (Teams, Web Chat …) |
| Toolsets (Web, Terminal, Browser, Dateien, Code) | Actions / Plugins / Connectors |
| Toolsets pro Plattform (`platform_toolsets`) | Actions pro Agent / Topic |
| Manuelle Freigaben, Command-Scanning | Human-in-the-Loop, Content Safety |
| Ollama (lokales LLM) | Azure OpenAI / Foundry-Modelle |
| Cronjobs mit eingeschränkten Rechten | Autonome Trigger / Flows |

---

## Architektur

```mermaid
flowchart TD
    U[📱 Telegram] -->|nur freigegebene User-ID| GW
    subgraph WSL2 ["WSL2 · Docker"]
        subgraph C ["Container: hermes · cap_drop ALL · 2 CPU / 2 GB"]
            GW[Gateway] --> A[Agent-Schleife<br/>max. 60 Turns]
            A --> P{Policy-Schicht<br/>Approvals · Allowlist<br/>Secret-Redaction}
            P --> T1[Web-Suche<br/>DuckDuckGo]
            P --> T2[Terminal /<br/>Code-Ausführung]
            P --> T3[Browser<br/>Chromium headless]
            P --> T4[Dateien<br/>/workspace]
            P --> T5[Memory · Skills<br/>Cron · Delegation]
        end
    end
    A <-->|OpenAI-kompatible API| O[("Ollama · Windows-Host<br/>gemma4 26B MoE, 64K Kontext<br/>RTX 5060 Ti 16 GB")]
    T4 <-.->|Bind-Mount| W[(Host: workspace/)]
```

- **Gateway:** nimmt Nachrichten über die Telegram Bot API an. Nur eine freigegebene User-ID darf den Agenten nutzen.
- **Agent-Schleife:** Das Modell plant, ruft Tools auf, wertet die Ergebnisse aus und korrigiert sich, maximal 60 Turns pro Aufgabe.
- **Modell:** Ollama läuft nativ auf dem Windows-Host, damit es die GPU direkt nutzen kann. Der Container spricht über die WSL-Bridge mit dem OpenAI-kompatiblen Endpoint.
- **Workspace:** Ein gemeinsamer Ordner zwischen Host und Container. Ergebnisse des Agenten liegen sofort im Explorer, und umgekehrt kann man Dateien für ihn ablegen.

---

## Sicherheitskonzept

Ein Agent, der Terminal-Befehle ausführen und im Web surfen kann, ist im Kern eine Remote-Code-Execution-Schnittstelle. Deshalb sichern mehrere Schichten unabhängig voneinander ab:

### Container-Ebene
| Maßnahme | Wirkung |
|---|---|
| `cap_drop: ALL` | Alle Linux-Capabilities entzogen … |
| `cap_add: CHOWN, SETUID, SETGID, DAC_OVERRIDE, FOWNER` | … und nur die zurückgegeben, die der Container zum Start braucht (User-Wechsel auf UID 1000, Dateirechte im Volume) |
| `HERMES_UID=1000` | Der Agent läuft nicht als root |
| `memory: 2g`, `cpus: 2.0` | Eine Endlosschleife oder ein Prozess außer Kontrolle kann den Host nicht lahmlegen |
| Eigenes Bridge-Netzwerk `hermes-net` | Vom Netzwerk der anderen Dienste auf dem Host getrennt |
| Nur gezielte Bind-Mounts | Sichtbar sind nur `data/` (Config, Memory) und `workspace/`, nicht das restliche Dateisystem |

### Agent-Ebene (`config.yaml`)
| Einstellung | Wirkung |
|---|---|
| `TELEGRAM_ALLOWED_USERS` | Der Bot antwortet nur auf freigegebene Telegram-User-IDs, alle anderen werden ignoriert |
| `approvals.mode: manual` | Riskante Tool-Aufrufe brauchen eine explizite Freigabe |
| `approvals.cron_mode: deny` | Autonome Cronjobs dürfen nichts ausführen, was eine Freigabe bräuchte. Ohne Mensch gibt es kein Risiko. |
| `delegation.subagent_auto_approve: false` | Sub-Agenten erben keine automatischen Freigaben |
| `security.redact_secrets` | Secrets werden in Tool-Ausgaben und Logs geschwärzt |
| `allow_private_urls: false` | Kein Zugriff des Browsers oder der Web-Tools auf interne Netzadressen (gegen SSRF ins Heimnetz) |
| `platform_toolsets` | Die Toolsets werden pro Kanal getrennt konfiguriert (CLI, Telegram …) und lassen sich einzeln einschränken |
| `agent.max_turns: 60`, Timeouts | Begrenzt Endlosschleifen und Kosten in Form von GPU-Zeit |

### Bewusst offene Punkte
Diese Stellen sind **noch nicht** so isoliert, wie es das Konzept vorsieht. Sie stehen unter [nächste Schritte](#grenzen--nächste-schritte):
- **Der Docker-Socket ist in den Container gemountet** (`/var/run/docker.sock`). Das Framework kann damit Sub-Container für die Code-Ausführung starten. Zugriff auf den Socket kommt aber praktisch Root-Rechten auf dem Host gleich.
- **Das Terminal-Backend ist `local`.** Befehle laufen im Hermes-Container selbst statt in einem Wegwerf-Container.
- **`no-new-privileges` ist noch nicht gesetzt.**
- **Command-Scanning (Tirith) ist zwar aktiviert, der Scanner aber nicht im Image installiert.** Wegen `tirith_fail_open: true` laufen Befehle dann ungeprüft durch, nur die manuellen Freigaben greifen.

---

## Lokale Modelle

Ollama-Modelle haben standardmäßig ein kleines Kontextfenster. Für Agenten reicht das nicht: System-Prompt, Tool-Definitionen, Memory und Tool-Ausgaben passen dann nicht hinein, und das Modell „vergisst“ mitten in der Aufgabe, was es tun sollte. Deshalb laufen alle Modelle über eigene Modelfiles:

```dockerfile
# Modelfile-gemma4-26b-64k
FROM gemma4:26b
PARAMETER num_ctx 65536     # 64K Kontext für Tool-Definitionen + Verlauf
PARAMETER num_predict 8192  # verhindert abgeschnittene Tool-Calls
```

| Modell | Rolle | Erfahrung |
|---|---|---|
| **`gemma4:26b` (MoE), 64K** | Standard für den Agenten | Bester Kompromiss aus Tool-Calling-Zuverlässigkeit und Geschwindigkeit auf 16 GB VRAM |
| `gemma4` (E4B), 64K | Schnelle, einfache Aufgaben, Vision-Hilfsmodell | Schnell, beim Verketten mehrerer Tools aber unzuverlässig |
| `devstral` (24B), 64K | Coding-Aufgaben | Stark bei Code, siehe [Modell-Auswertung im MarkOne-Projekt](https://github.com/roundhere/MarkOne/blob/main/.ai/docs/MODEL_EVALUATION.md) |
| `qwen3.5:27b`, 64K | Reasoning-Tests | Gute Antworten, für interaktive Nutzung zu langsam |

**Hardware:** RTX 5060 Ti (16 GB VRAM), Ryzen 7 5700X, 32 GB RAM, Windows 11 + WSL2.

---

## Was der Agent kann

Getestet und im Einsatz:

- ✅ **Web-Recherche** über DuckDuckGo und öffentliche APIs (z. B. Open-Meteo, CoinGecko)
- ✅ **Code schreiben und ausführen**, Terminal-Befehle mit Freigabe
- ✅ **Browser-Automatisierung** mit headless Chromium
- ✅ **Dateien lesen und schreiben** im gemeinsamen Workspace
- ✅ **Skills** selbstständig finden und laden, z. B. YouTube-Videos zusammenfassen
- ✅ **Memory über Sessions hinweg**
- ✅ **Aufgaben mit mehreren Schritten und Fehlerkorrektur**, z. B. eigenständiges Debugging von Infrastrukturproblemen
- ✅ **Autonome, zeitgesteuerte Aufgaben** über Cronjobs
- ⚠️ **Vision über Telegram:** Bilder kommen an, die Analyse mit dem lokalen Modell ist unzuverlässig

---

## Beispiel: autonomer Cronjob

**Inbox-Summarizer:** Der Agent überwacht einen Ablageordner. Legt man dort eine Datei ab, auch vom Handy über einen Sync-Ordner, fasst er sie zusammen und schickt das Ergebnis per Telegram.

```mermaid
flowchart LR
    F[Datei in<br/>workspace/inbox] --> J{{Cron · alle 2 min}}
    J --> R[read_file]
    R --> S[Zusammenfassung<br/>Titel · Kernaussage · Punkte]
    S --> M[Telegram-Nachricht]
```

- Läuft ohne menschliche Interaktion. Deshalb gilt `cron_mode: deny`: Alles, was eine Freigabe bräuchte, wird abgelehnt statt ausgeführt.
- Die Ausgabe hat ein festes Format, damit auch ein lokales Modell verlässliche Ergebnisse liefert.

---

## Setup

**Voraussetzungen:** Docker (in WSL2 oder Linux), Ollama mit GPU, ein Telegram-Bot-Token von `@BotFather`

```bash
# 1. Modell mit großem Kontext anlegen (auf dem Ollama-Host)
ollama pull gemma4:26b
ollama create gemma4-26b-64k -f modelfiles/Modelfile-gemma4-26b-64k

# 2. Ollama-Endpoint eintragen
#    unter WSL: IP des Windows-Hosts → ip route show default | awk '{print $3}'
#    in docker-compose.yml:  OLLAMA_HOST=http://<host-ip>:11434
#    in data/config.yaml:    model.base_url: http://<host-ip>:11434/v1

# 3. Telegram-Token in data/.env eintragen (wird nie committet)

# 4. Starten
docker compose up -d --build
docker logs hermes --tail 20
```

`start.sh` startet beim Container-Start das Gateway und danach die CLI. Ein Boot-Skript in WSL, angestoßen über die Windows-Aufgabenplanung, startet nach einem Neustart Ollama, Docker und Hermes automatisch.

### Projektstruktur

```
HermesAgent/
├── docker-compose.yml   ← Container, Härtung, Limits, Netzwerk
├── Dockerfile           ← Basis-Image + DuckDuckGo-Suche + Chromium
├── start.sh             ← Gateway + CLI starten
├── modelfiles/          ← Ollama-Modelfiles (64K Kontext)
├── data/                ← Config, Memory, Skills, Sessions  (nicht im Git)
└── workspace/           ← Gemeinsamer Ordner Host ↔ Agent  (nicht im Git)
```

---

## Betrieb & Troubleshooting

Probleme, die im Betrieb aufgetreten sind, und wie sie gelöst wurden:

| Symptom | Ursache | Lösung |
|---|---|---|
| `Response truncated`, abgebrochene Tool-Calls | `num_predict` zu klein | Modelfile mit `num_predict 8192` |
| Agent vergisst die Aufgabe mitten im Ablauf | Standard-Kontextfenster von Ollama zu klein | Modelfile mit `num_ctx 65536` |
| `0 models` im Modell-Picker | Ollama auf dem Host gestoppt | `ollama serve`, Autostart über das Boot-Skript |
| `Unknown provider` | Ollama nicht als Provider registriert | Abschnitt `custom_providers` in `config.yaml` |
| `web_search` fehlt | Kein Such-Backend gesetzt | `web.backend: ddgs` und Paket `ddgs` im Dockerfile |
| `s6-rmrf: Permission denied` beim Neustart | Container nicht sauber beendet | `docker rm -f hermes && docker compose up -d` statt `restart` |
| `/workspace` im Agenten leer | Veralteter Sub-Container mit altem Mount | Sub-Container entfernen |

---

## Grenzen & nächste Schritte

**Bewusste Kompromisse**
- Lokale Modelle sind beim Verketten vieler Tools spürbar unzuverlässiger als Cloud-Modelle wie Claude oder GPT. Dieses Projekt macht den Tausch Kosten/Datenschutz gegen Zuverlässigkeit bewusst sichtbar.
- Für eine Person gebaut, ohne Rechtekonzept für mehrere Nutzer.

**Nächste Schritte**
- [ ] Docker-Socket entfernen oder durch einen Socket-Proxy mit Allowlist ersetzen (nur Container starten/stoppen)
- [ ] Terminal-Backend auf `docker` umstellen: jeder Befehl in einem Wegwerf-Container ohne Netzwerk
- [ ] `security_opt: no-new-privileges:true` und ein Read-only-Root-Dateisystem
- [ ] Tirith ins Image aufnehmen und auf `tirith_fail_open: false` umstellen (ohne Scanner keine Ausführung)
- [ ] Cloud-Fallback für komplexe Aufgaben (`fallback_providers`), lokal bleibt der Standard
- [ ] Vision stabilisieren
