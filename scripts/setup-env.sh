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

# 4. Android SDK (per `flutter build apk` dell'app dei tablet). Download solo da dl.google.com,
#    archivio verificato con lo SHA-1 pubblicato da Google nel repository2-3.xml.
#    Le versioni di piattaforma/build-tools sono quelle richieste dal Gradle generato da Flutter
#    (apps/admin/android): se Flutter le alza, la build le scarica da sola (licenze già accettate).
ANDROID_SDK=/opt/android-sdk
# cmdline-tools 12.0 (classic sdkmanager; the 2026 releases replace it with the new `android` CLI).
CMDLINE_ZIP=commandlinetools-linux-11076708_latest.zip
CMDLINE_SHA1=d313adb7aedccf6cf0cfca51ec180f0059f5f8f8
ANDROID_PACKAGES=("platform-tools" "platforms;android-36" "platforms;android-35" "platforms;android-34"
  "build-tools;36.0.0" "ndk;28.2.13676358" "cmake;3.22.1")
SDKMANAGER="$ANDROID_SDK/cmdline-tools/latest/bin/sdkmanager"
if [ -x "$SDKMANAGER" ]; then
  log "android cmdline-tools già presenti"
else
  log "installo android cmdline-tools in $ANDROID_SDK"
  tmp=$(mktemp -d)
  curl -fsSL "https://dl.google.com/android/repository/$CMDLINE_ZIP" -o "$tmp/cmdline.zip"
  echo "$CMDLINE_SHA1  $tmp/cmdline.zip" | sha1sum -c --quiet -
  $SUDO mkdir -p "$ANDROID_SDK/cmdline-tools"
  (cd "$tmp" && unzip -q cmdline.zip)            # estrae cmdline-tools/
  $SUDO rm -rf "$ANDROID_SDK/cmdline-tools/latest"
  $SUDO mv "$tmp/cmdline-tools" "$ANDROID_SDK/cmdline-tools/latest"
  rm -rf "$tmp"
fi
if [ ! -f /etc/profile.d/android.sh ]; then
  cat <<'PROFILE' | $SUDO tee /etc/profile.d/android.sh >/dev/null
export ANDROID_HOME=/opt/android-sdk
export ANDROID_SDK_ROOT=/opt/android-sdk
export PATH="$PATH:/opt/android-sdk/cmdline-tools/latest/bin:/opt/android-sdk/platform-tools"
PROFILE
fi
export ANDROID_HOME="$ANDROID_SDK" ANDROID_SDK_ROOT="$ANDROID_SDK"
missing=()
for p in "${ANDROID_PACKAGES[@]}"; do
  [ -d "$ANDROID_SDK/${p//;//}" ] || missing+=("$p")
done
if [ ${#missing[@]} -eq 0 ] && [ -d "$ANDROID_SDK/licenses" ]; then
  log "pacchetti android già presenti (${ANDROID_PACKAGES[*]})"
else
  # Accettazione delle licenze dell'SDK: passo standard per poter compilare.
  log "accetto le licenze dell'Android SDK"
  # `yes` termina con SIGPIPE quando sdkmanager chiude: con pipefail non deve far fallire lo script.
  { yes || true; } | $SUDO "$SDKMANAGER" --sdk_root="$ANDROID_SDK" --licenses >/dev/null
  log "installo ${missing[*]:-pacchetti android}"
  $SUDO "$SDKMANAGER" --sdk_root="$ANDROID_SDK" "${ANDROID_PACKAGES[@]}" >/dev/null
fi
if [ "$(flutter config --list 2>/dev/null | sed -n 's/^ *android-sdk: *//p')" != "$ANDROID_SDK" ]; then
  log "flutter config --android-sdk $ANDROID_SDK"
  flutter config --android-sdk "$ANDROID_SDK" >/dev/null
else
  log "flutter usa già $ANDROID_SDK"
fi
log "pronto"
