#!/usr/bin/env bash
# Statusline Claude Code — quotas réels (contexte, fenêtres 5h/7j du compte)
# + agrégats locaux de coûts/tokens (jour, 7j glissants, bloc 5h) via ccusage.
#
# Le payload JSON reçu sur stdin par un script statusLine contient, quand
# disponible, les VRAIES données serveur de l'abonnement Claude :
#   .context_window.used_percentage      → % de la fenêtre de contexte utilisée
#   .rate_limits.five_hour.used_percentage / .resets_at
#   .rate_limits.seven_day.used_percentage / .resets_at
# (rate_limits absent si pas encore de 1ère réponse API dans la session, ou
# compte non-abonné : le script tombe alors sur "n/a", voir plus bas). ccusage
# (parsing local des transcripts, indépendant du plan) complète avec les
# coûts/tokens que le payload ne fournit pas.

set -uo pipefail

CC="$HOME/.npm-global/bin/ccusage"
[ -x "$CC" ] || CC="ccusage"

input="$(cat)"

# ── Couleurs (désactivables : NO_COLOR=1 ou terminal non-tty) ──────────────
if [ -z "${NO_COLOR:-}" ]; then
  DIM=$'\033[2m'; BOLD=$'\033[1m'; RESET=$'\033[0m'
  CYAN=$'\033[36m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RED=$'\033[31m'; MAGENTA=$'\033[35m'
else
  DIM=""; BOLD=""; RESET=""; CYAN=""; GREEN=""; YELLOW=""; RED=""; MAGENTA=""
fi

# couleur d'un pourcentage selon seuil d'alerte (0-49 ok, 50-79 attention, 80+ critique)
pct_color() {
  local p="${1%.*}"
  [ -z "$p" ] && { printf ""; return; }
  if [ "$p" -ge 80 ]; then printf "%s" "$RED"
  elif [ "$p" -ge 50 ]; then printf "%s" "$YELLOW"
  else printf "%s" "$GREEN"
  fi
}

# nombre entier -> notation compacte (1.2K, 3.4M, 1.1B)
fmt_compact() {
  awk -v n="${1:-0}" 'BEGIN{
    n = n + 0;
    if (n < 1000)        { printf "%d", n; exit }
    if (n < 1000000)     { printf "%.1fK", n/1000; exit }
    if (n < 1000000000)  { printf "%.1fM", n/1000000; exit }
    printf "%.1fB", n/1000000000
  }'
}

# reset_in <epoch_seconds> -> "Xh Ym" avant reset, ou "" si absent
reset_in() {
  local resets_at="$1"
  [ -n "$resets_at" ] && [ "$resets_at" != "null" ] || { echo ""; return; }
  local now diff
  now=$(date +%s)
  diff=$((resets_at - now))
  [ "$diff" -lt 0 ] && diff=0
  local d=$((diff / 86400)) h=$(((diff % 86400) / 3600)) m=$(((diff % 3600) / 60))
  if [ "$d" -gt 0 ]; then printf "%dj%02dh" "$d" "$h"
  else printf "%dh%02dm" "$h" "$m"
  fi
}

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

# ── ccusage en parallèle (coûts/tokens locaux — pas dans le payload) ───────
printf '%s' "$input" | "$CC" statusline >"$tmpdir/ccusage_line" 2>/dev/null &
pid_ccusage=$!

TODAY="$(date +%Y%m%d)"
SEVEN_DAYS_AGO="$(date -d '6 days ago' +%Y%m%d 2>/dev/null || date -v-6d +%Y%m%d)"

"$CC" daily -s "$TODAY"          -j -O >"$tmpdir/daily.json"  2>/dev/null &
pid_daily=$!
"$CC" daily -s "$SEVEN_DAYS_AGO" -j -O >"$tmpdir/weekly.json" 2>/dev/null &
pid_weekly=$!

wait "$pid_ccusage" "$pid_daily" "$pid_weekly" 2>/dev/null

daily_json="$(cat "$tmpdir/daily.json" 2>/dev/null || echo '{}')"
weekly_json="$(cat "$tmpdir/weekly.json" 2>/dev/null || echo '{}')"

sep=" ${DIM}·${RESET} "

# ── Ligne 1 : quotas RÉELS du compte (modèle, contexte, fenêtres 5h/7j) ────
model_name=$(jq -r '.model.display_name // "?"' <<<"$input")

ctx_pct=$(jq -r '.context_window.used_percentage // empty' <<<"$input")
ctx_str="${DIM}n/a${RESET}"
[ -n "$ctx_pct" ] && ctx_str="$(pct_color "$ctx_pct")$(printf "%.0f%%" "$ctx_pct")${RESET}"

h5_pct=$(jq -r '.rate_limits.five_hour.used_percentage // empty' <<<"$input")
h5_reset=$(jq -r '.rate_limits.five_hour.resets_at // empty' <<<"$input")
h5_str="${DIM}n/a${RESET}"
if [ -n "$h5_pct" ]; then
  h5_str="$(pct_color "$h5_pct")$(printf "%.0f%%" "$h5_pct")${RESET}"
  [ -n "$h5_reset" ] && h5_str="$h5_str ${DIM}↺$(reset_in "$h5_reset")${RESET}"
fi

d7_pct=$(jq -r '.rate_limits.seven_day.used_percentage // empty' <<<"$input")
d7_reset=$(jq -r '.rate_limits.seven_day.resets_at // empty' <<<"$input")
d7_str="${DIM}n/a${RESET}"
if [ -n "$d7_pct" ]; then
  d7_str="$(pct_color "$d7_pct")$(printf "%.0f%%" "$d7_pct")${RESET}"
  [ -n "$d7_reset" ] && d7_str="$d7_str ${DIM}↺$(reset_in "$d7_reset")${RESET}"
fi

line1="${BOLD}${CYAN}${model_name}${RESET}${sep}${DIM}ctx${RESET} ${ctx_str}${sep}${DIM}5h${RESET} ${h5_str}${sep}${DIM}7j${RESET} ${d7_str}"

# ── Ligne 2 : coûts (session/jour/bloc, burn rate) via ccusage, sans le
#    contexte qu'il recalcule lui-même (déjà affiché en ligne 1, en mieux) ──
line2_raw=$(sed -E 's/ \| 🧠[^|]*$//' "$tmpdir/ccusage_line" 2>/dev/null)
if [ -n "$line2_raw" ]; then
  line2="${DIM}\$${RESET} ${line2_raw}"
else
  line2="${DIM}\$ ccusage indisponible${RESET}"
fi

# ── Ligne 3 : conso du jour, toutes sessions confondues ─────────────────────
d_in=$(jq -r '.totals.inputTokens // 0'         <<<"$daily_json")
d_out=$(jq -r '.totals.outputTokens // 0'       <<<"$daily_json")
d_cread=$(jq -r '.totals.cacheReadTokens // 0'  <<<"$daily_json")
d_ccreate=$(jq -r '.totals.cacheCreationTokens // 0' <<<"$daily_json")
d_total=$(jq -r '.totals.totalTokens // 0'      <<<"$daily_json")
d_cost=$(jq -r '.totals.totalCost // 0'         <<<"$daily_json")

line3="${DIM}jour${RESET} ${BOLD}${MAGENTA}$(fmt_compact "$d_total")${RESET} tok${sep}in $(fmt_compact "$d_in") · out $(fmt_compact "$d_out") · cache $(fmt_compact "$d_cread")/$(fmt_compact "$d_ccreate")${sep}${BOLD}\$$(printf "%.2f" "$d_cost")${RESET}"

# ── Ligne 4 : agrégat glissant 7 jours (local) + contexte projet ───────────
w_total=$(jq -r '.totals.totalTokens // 0' <<<"$weekly_json")
w_cost=$(jq -r '.totals.totalCost // 0'    <<<"$weekly_json")

cwd=$(jq -r '.workspace.current_dir // .cwd // empty' <<<"$input")
branch=""
if [ -n "$cwd" ] && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch="$(git -C "$cwd" branch --show-current 2>/dev/null)"
  [ -n "$branch" ] || branch="(detached)"
fi
dirname_short="${cwd##*/}"

line4="${DIM}7j local${RESET} ${BOLD}${MAGENTA}$(fmt_compact "$w_total")${RESET} tok${sep}\$$(printf "%.2f" "$w_cost")"
[ -n "$branch" ] && line4="$line4${sep}${DIM}⎇${RESET} ${branch}${DIM} · ${RESET}${dirname_short}"

printf '%s\n%s\n%s\n%s\n' "$line1" "$line2" "$line3" "$line4"
