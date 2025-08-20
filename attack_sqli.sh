# 1) 스크립트 생성 (전체 블록을 한 번에 붙여넣기)
cat > attack_sqli_ok.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Usage: ./attack_sqli_ok.sh <ROCKY_IP> [PORT=5000]
TARGET_IP="${1:-}"; PORT="${2:-5000}"
[[ -z "$TARGET_IP" ]] && { echo "Usage: $0 <ROCKY_IP> [PORT=5000]"; exit 1; }
URL="http://${TARGET_IP}:${PORT}/detect"
echo "[*] Target: $URL"

command -v jq >/dev/null 2>&1 || { apt update -y && apt install -y jq; }
CURL='curl -sS --connect-timeout 3 --max-time 6 --retry 0 --fail-with-body'

ts="$(date +%Y%m%d_%H%M%S)"; out_dir="$HOME/sqli_results_${ts}"
mkdir -p "$out_dir"
detail_csv="$out_dir/detail.csv"
summary_txt="$out_dir/summary.txt"
echo "payload,result,label,confidence" > "$detail_csv"

payloads=(
  "SELECT * FROM users WHERE id=1 OR 1=1;"
  "SELECT * FROM users WHERE id='1' OR '1'='1';"
  "' OR ''='"
  "'; DROP TABLE users; --"
)

total=0; detected=0; missed=0; errors=0
for p in "${payloads[@]}"; do
  total=$((total+1))
  jp=$(printf '%s' "$p" | sed 's/"/\\"/g')
  resp=$($CURL -X POST -H 'Content-Type: application/json' \
               -d "{\"query\":\"$jp\"}" "$URL" || true)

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
done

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
EOF

# 2) 윈도우 줄바꿈 제거 + 실행 권한
sed -i 's/\r$//' attack_sqli_ok.sh
chmod +x attack_sqli_ok.sh

# 3) 실행 (반드시 bash로!)
#bash -x ./attack_sqli_ok.sh 192.168.35.121 5000 | tee debug.log

