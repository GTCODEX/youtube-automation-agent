#!/usr/bin/env bash
# Codespaces / devcontainer bootstrap for YouTube Automation Agent.
#
# Installs FFmpeg, Chromium and the npm dependencies, then creates a .env with
# a generated API_KEY and DASHBOARD_PASSWORD so the forwarded URL is not open
# to anyone who finds it. Safe to re-run: existing .env values are preserved.
set -euo pipefail

cd "$(dirname "$0")/.."

echo "==> Installing FFmpeg…"
# System packages must never abort the bootstrap: the dashboard is useful
# without video rendering, so a failed apt run only disables that feature.
if command -v ffmpeg >/dev/null 2>&1; then
  echo "    ffmpeg already present: $(ffmpeg -version 2>/dev/null | head -1)"
else
  if sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends \
      ffmpeg ca-certificates curl fonts-liberation fonts-dejavu-core >/dev/null; then
    echo "    ffmpeg: $(ffmpeg -version 2>/dev/null | head -1)"
  else
    echo "    ! FFmpeg could not be installed. Video rendering will be unavailable."
    echo "      Retry later with: sudo apt-get install -y ffmpeg"
  fi
fi

echo "==> Installing npm dependencies (this takes a few minutes)…"
# Prefer the lockfile, but never leave the user with a half-broken checkout.
if [ -f package-lock.json ] && npm ci --no-audit --no-fund; then
  echo "    Installed from package-lock.json."
elif npm install --no-audit --no-fund; then
  echo "    Installed via npm install (lockfile install failed; retried)."
else
  echo "" >&2
  echo "WARNING: npm dependencies did not finish installing." >&2
  echo "Native modules (sqlite3, sharp) compile from source when no prebuilt" >&2
  echo "binary exists, which needs nodejs.org to be reachable for headers." >&2
  echo "Recover inside the container with:" >&2
  echo "    npm install && npm rebuild sqlite3 sharp" >&2
  echo "Continuing so the codespace still opens." >&2
fi

echo "==> Verifying native modules…"
if node -e "require('sqlite3'); require('sharp');" 2>/dev/null; then
  echo "    sqlite3 and sharp load correctly."
else
  echo "    ! Native modules failed to load. Retrying a source build…"
  if npm rebuild sqlite3 sharp >/dev/null 2>&1 && node -e "require('sqlite3'); require('sharp');" 2>/dev/null; then
    echo "    Recovered after rebuild."
  else
    echo "    ! sqlite3/sharp still broken. The dashboard will not start."
    echo "      Retry: npm rebuild sqlite3 sharp"
  fi
fi

echo "==> Installing Chromium for slideshow rendering…"
# Playwright's Chromium is only needed when rendering video; a failure here
# should not block the dashboard from coming up.
npx playwright install chromium --with-deps || \
  echo "    ! Chromium install failed; video rendering will be unavailable until it succeeds."

echo "==> Preparing .env…"

# Random secrets without assuming openssl exists.
rand_hex() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex "$1"
  else
    od -An -tx1 -N "$1" /dev/urandom | tr -d ' \n'
  fi
}

rand_password() {
  # Truncate with bash expansion, not `head -c`: under `set -o pipefail` an
  # early-closing head sends SIGPIPE to the upstream command and the whole
  # pipeline returns non-zero, which would abort the script via `set -e`.
  local raw
  raw="$(rand_hex 10)"
  printf '%s' "${raw:0:16}"
}

# dotenv keeps the FIRST match for a key, so a value must be replaced in place.
# Appending would leave an earlier empty `API_KEY=` from .env.example winning.
upsert_env() {
  local key="$1" value="$2"
  if grep -q "^${key}=" .env; then
    # Use a temp file: -i behaves differently between GNU and BSD sed.
    awk -v k="$key" -v v="$value" \
      '$0 ~ "^" k "=" { print k "=" v; next } { print }' .env > .env.tmp
    mv .env.tmp .env
  else
    printf '%s=%s\n' "$key" "$value" >> .env
  fi
}

if [ ! -f .env ]; then
  cp .env.example .env
  echo "    Created .env from .env.example."
else
  echo "    .env already exists; keeping existing values."
fi

# Bind to all interfaces so the forwarded port reaches the server.
upsert_env HOST 0.0.0.0
upsert_env PORT 3456
upsert_env NODE_ENV development

# Always require a sign-in: Codespaces forwards the port publicly. Keep an
# existing non-empty secret rather than rotating it on every rebuild.
# `grep` exits 1 when the key is absent, which `set -e` would treat as fatal.
existing_password="$(grep '^DASHBOARD_PASSWORD=' .env | head -1 | cut -d= -f2- || true)"
if [ -z "${existing_password}" ]; then
  upsert_env DASHBOARD_PASSWORD "$(rand_password)"
fi
existing_key="$(grep '^API_KEY=' .env | head -1 | cut -d= -f2- || true)"
if [ -z "${existing_key}" ]; then
  upsert_env API_KEY "$(rand_hex 16)"
fi
existing_session_secret="$(grep '^DASHBOARD_SESSION_SECRET=' .env | head -1 | cut -d= -f2- || true)"
if [ -z "${existing_session_secret}" ]; then
  upsert_env DASHBOARD_SESSION_SECRET "$(rand_hex 32)"
fi
echo "    API_KEY and DASHBOARD_PASSWORD are set."

echo ""
echo "=============================================================="
echo " Setup complete."
echo ""
echo " Your dashboard credentials (also stored in .env):"
echo "   DASHBOARD_PASSWORD = $(grep '^DASHBOARD_PASSWORD=' .env | cut -d= -f2-)"
echo "   API_KEY            = $(grep '^API_KEY=' .env | cut -d= -f2-)"
echo ""
echo " Start the server:   npm start        (real app, needs an AI key)"
echo " Or the sandbox:     npm run demo     (seeded sample content)"
echo " Then open the forwarded port 3456 URL."
echo "=============================================================="
