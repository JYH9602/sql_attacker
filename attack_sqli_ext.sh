#!/usr/bin/env bash
set -euo pipefail

URL="http://192.168.35.121:5000/detect"          # 고정 Rocky API
PAYFILE="${1:-/root/payloads_blind_time.txt}"   # 기본 페이로드 파일

command -v jq >/dev/null 2>&1 || { apt update -y && apt install -y jq; }
CURL='curl -sS --connect-timeout 4 --max-time 10 --retry 0 --fail-with-body'

ts="$(date +%Y%m%d_%H%M%S)"; out_dir="$HOME/sqli_results_${ts}"
mkdir -p "$out_dir"
detail_csv="$out_dir/detail.csv"
summary_txt="$out_dir/summary.txt"
echo "payload,result,label,confidence" > "$detail_csv"

total=0; detected=0; missed=0; errors=0
while IFS= read -r p || [[ -n "$p" ]]; do
  [[ -z "${p// }" ]] && continue
  total=$((total+1))
  jp=$(printf '%s' "$p" | sed 's/"/\\"/g')
  resp=$($CURL -X POST -H 'Content-Type: application/json' -d "{\"query\":\"$jp\"}" "$URL" || true)
  label=$(printf '%s' "$resp" | jq -r '.label // empty' 2>/dev/null || echo "")
  conf=$(printf '%s' "$resp"  | jq -r '.confidence // empty' 2>/dev/null || echo "")
  if [[ -z "$label" ]]; then
    errors=$((errors+1)); echo "\"$p\",error,," >> "$detail_csv"; continue
  fi
  if [[ "$label" == "attack" ]]; then
    detected=$((detected+1)); echo "\"$p\",detected,$label,${conf:-}" >> "$detail_csv"
  else
    missed=$((missed+1));   echo "\"$p\",missed,$label,${conf:-}"   >> "$detail_csv"
  fi
done < "$PAYFILE"

{
  echo "==== Summary ===="
  echo "Total attempts    : $total"
  echo "Detected(attacks) : $detected"
  echo "Missed            : $missed"
  echo "Errors            : $errors"
  if [[ $total -gt 0 ]]; then
    rate=$(awk -v d="$detected" -v t="$total" 'BEGIN{printf "%.1f", (d/t)*100}')
    echo "Detection rate    : $rate %"
  fi
  echo
  echo "[*] CSV report: $detail_csv"
  echo "[*] TXT report: $summary_txt"
} | tee "$summary_txt"
