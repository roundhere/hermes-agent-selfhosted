# Hermes Agent — Setup & Recovery Guide
*ThunderJet | RTX 5060 Ti 16GB | WSL2 Ubuntu*

---

## Verzeichnisstruktur

```
E:\AICoding\
├── HermesAgent\
│   ├── docker-compose.yml      ← Haupt-Config
│   ├── Dockerfile              ← Custom Image mit ddgs
│   └── data\                   ← Persistente Daten
│       ├── config.yaml         ← Hermes Config
│       ├── .env                ← API Keys
│       └── memories\           ← Agent Memory
├── OllamaModels\
│   └── modelfiles\
│       ├── Modelfile-gemma4-64k
│       ├── Modelfile-devstral-64k
│       └── Modelfile-qwen35-64k
```

---

## docker-compose.yml

```yaml
services:
  hermes:
    build: .
    container_name: hermes
    restart: unless-stopped
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
    cap_add:
      - CHOWN
      - SETUID
      - SETGID
    environment:
      - HERMES_UID=1000
      - OLLAMA_HOST=http://172.21.64.1:11434
    volumes:
      - /mnt/e/AICoding/HermesAgent/data:/opt/data
    deploy:
      resources:
        limits:
          memory: 2g
          cpus: "2.0"
    extra_hosts:
      - "ollama-host:172.21.64.1"
    networks:
      - hermes-net

networks:
  hermes-net:
    driver: bridge
```

---

## Dockerfile

```dockerfile
FROM nousresearch/hermes-agent:latest
USER root
RUN uv pip install ddgs --python /opt/hermes/.venv/bin/python3 --no-cache
```

---

## config.yaml — Wichtige Abschnitte

```yaml
model:
  default: gemma4-64k:latest
  provider: ollama
  base_url: http://172.21.64.1:11434/v1
  context_length: 65536

providers:
  ollama:
    api_mode: chat_completions

toolsets:
- hermes-cli
- web

agent:
  max_turns: 60

web:
  backend: ddgs
  search_backend: ''
  extract_backend: ''

custom_providers:
- name: ollama
  base_url: http://172.21.64.1:11434/v1
  api_mode: chat_completions

platform_toolsets:
  cli:
  - hermes-cli
  - browser
  - web
  - terminal
  - file
  - memory
  - skills
  - todo
  - session_search
  - clarify
  - delegation
  - cronjob
  - messaging
  - tts
  - vision
  - code_execution
```

---

## Modelfiles (PowerShell)

```powershell
# Gemma4 64K (empfohlen — schnell, gutes Tool-Calling)
@"
FROM gemma4
PARAMETER num_ctx 65536
PARAMETER num_predict 8192
"@ | Out-File "E:\AICoding\OllamaModels\modelfiles\Modelfile-gemma4-64k" -Encoding utf8
ollama create gemma4-64k -f "E:\AICoding\OllamaModels\modelfiles\Modelfile-gemma4-64k"

# Devstral 64K (gut für Coding)
@"
FROM devstral:latest
PARAMETER num_ctx 65536
PARAMETER num_predict 8192
"@ | Out-File "E:\AICoding\OllamaModels\modelfiles\Modelfile-devstral-64k" -Encoding utf8
ollama create devstral-64k -f "E:\AICoding\OllamaModels\modelfiles\Modelfile-devstral-64k"

# Qwen3.5 64K (beste Qualität, langsamer)
@"
FROM qwen3.5:27b
PARAMETER num_ctx 65536
PARAMETER num_predict 8192
"@ | Out-File "E:\AICoding\OllamaModels\modelfiles\Modelfile-qwen35-64k" -Encoding utf8
ollama create qwen3.5-64k -f "E:\AICoding\OllamaModels\modelfiles\Modelfile-qwen35-64k"
```

---

## Tägliche Befehle

```bash
# Hermes starten
cd /mnt/e/AICoding/HermesAgent
docker compose up -d
docker exec -it hermes hermes

# Hermes neu starten (IMMER rm -f, nie restart!)
docker rm -f hermes && docker compose up -d

# Modell wechseln (in Hermes CLI)
/model devstral-64k:latest
/model gemma4-64k:latest
/model qwen3.5-64k:latest

# Logs checken
docker logs hermes --tail 20

# Ollama starten (Windows PowerShell)
ollama serve

# Ollama Modelle auflisten
ollama list
```

---

## Troubleshooting

| Problem | Ursache | Fix |
|---------|---------|-----|
| `s6-rmrf: Permission denied` | Container nicht sauber gestoppt | `docker rm -f hermes && docker compose up -d` |
| `0 models` im Picker | Ollama gestoppt | `ollama serve` in PowerShell |
| `Unknown provider` | custom_providers fehlt in config | Abschnitt oben in config.yaml einfügen |
| `Response truncated` | num_predict zu klein | Modelfile mit `num_predict 8192` neu erstellen |
| `web_search` fehlt | web backend leer | `sed -i '/^web:/{n;s/backend: .*/backend: ddgs/}' config.yaml` |
| `AuthenticationError OpenRouter` | provider falsch | provider auf `ollama` setzen in config.yaml |
| ddgs nicht installiert | Package fehlt | Image neu bauen mit Dockerfile |

---

## Netzwerk

```
Windows Host
├── Ollama Service → localhost:11434
├── WSL2 Bridge IP → 172.21.64.1
└── Docker Container (hermes)
    └── Ollama via → http://172.21.64.1:11434/v1
```

---

## Sicherheit

- `cap_drop: ALL` — keine Linux Capabilities
- `no-new-privileges` — keine Privilege Escalation
- `ANTHROPIC_API_KEY` — NIEMALS in Shell-History, nur in `/opt/data/.env`
- API Keys mit Usage Limit auf console.anthropic.com erstellen

---

## Nächste geplante Schritte

- [ ] Telegram Bot einrichten (`hermes gateway setup`)
- [ ] Docker Socket mounten für Code Execution
- [ ] MarkOne als `/workspace` einbinden
- [ ] MacBook Computer Use via Tailscale