#!/usr/bin/env bash
# Installa (in modo idempotente) tutto ciò che serve al progetto in un container nuovo.
# Nessun segreto in questo file.
set -euo pipefail

export PATH="/opt/node22/bin:/opt/flutter/bin:$PATH"
SUDO=""; [ "$(id -u)" -eq 0 ] || SUDO="sudo"
FLUTTER_DIR=/opt/flutter

log() { printf '== %s\n' "$*"; }

# 1. PostgreSQL 16 + pgTAP
if [ -x /usr/lib/postgresql/16/bin/postgres ] && [ -f /usr/share/postgresql/16/extension/pgtap.control ]; then
  log "postgresql-16 e pgTAP già presenti"
else
  log "installo postgresql-16 e postgresql-16-pgtap"
  $SUDO apt-get update -y
  DEBIAN_FRONTEND=noninteractive $SUDO apt-get install -y postgresql-16 postgresql-16-pgtap
fi

# 2. deno e supabase CLI (npm)
if command -v deno >/dev/null 2>&1; then log "deno già presente"; else log "installo deno"; npm i -g deno; fi
# CLI 2.x (v2.stable): usa supabase/config.toml, come descritto nei documenti del progetto
# (la 3.x passa a config.jsonc).
if command -v supabase >/dev/null 2>&1 && [ "$(supabase --version | cut -d. -f1)" = "2" ]; then
  log "supabase CLI 2.x già presente"
else
  log "installo supabase CLI 2.x"; npm i -g supabase@2
fi

# 3. Flutter stable
if [ -x "$FLUTTER_DIR/bin/flutter" ]; then
  log "flutter già presente"
else
  log "installo flutter stable"
  url=$(curl -fsSL https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json | python3 -c '
import json,sys
d=json.load(sys.stdin)
h=d["current_release"]["stable"]
r=[x for x in d["releases"] if x["hash"]==h and x["channel"]=="stable"][0]
print(d["base_url"]+"/"+r["archive"])')
  tmp=$(mktemp -d)
  curl -fsSL "$url" -o "$tmp/flutter.tar.xz"
  $SUDO mkdir -p "$(dirname "$FLUTTER_DIR")"
  $SUDO tar -xJf "$tmp/flutter.tar.xz" -C "$(dirname "$FLUTTER_DIR")"
  rm -rf "$tmp"
fi
if [ ! -f /etc/profile.d/flutter.sh ]; then
  echo 'export PATH="$PATH:/opt/flutter/bin"' | $SUDO tee /etc/profile.d/flutter.sh >/dev/null
fi
# flutter come root: git considera sicura la directory
git config --global --get-all safe.directory | grep -qx "$FLUTTER_DIR" || git config --global --add safe.directory "$FLUTTER_DIR"
export FLUTTER_SUPPRESS_ANALYTICS=true CI=true
flutter config --no-analytics >/dev/null 2>&1 || true
MARK="$FLUTTER_DIR/bin/cache/.hamburgeria-web-precached"
if [ -f "$MARK" ]; then
  log "flutter web già precaricato"
else
  log "flutter precache --web"
  flutter precache --web
  $SUDO touch "$MARK"
fi
log "pronto"
