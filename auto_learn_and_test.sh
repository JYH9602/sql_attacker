#!/usr/bin/env bash
set -euo pipefail

ROCKY_IP="192.168.35.121"
API_PORT="5000"
PROJECT_DIR="/root/sql-secure"      # Rocky
ATTACK_SCRIPT="/root/attack_sqli_ext.sh"
PAYFILE="${1:-/root/payloads_full.txt}"  # 인자로 다른 페이로드 파일 지정 가능
SSH_USER="root"; SSH_PORT="22"
SSH=(ssh -p "$SSH_PORT"); SCP=(scp -P "$SSH_PORT")

command -v jq >/dev/null 2>&1 || { apt update -y && apt install -y jq; }

run_attack () {
  echo "[*] Attack: $ATTACK_SCRIPT $PAYFILE"
  bash "$ATTACK_SCRIPT" "$PAYFILE" >/dev/null
  LATEST=$(ls -1dt /root/sqli_results_* | head -n1)
  echo "[*] Latest: $LATEST"
  echo "$LATEST"
}

make_missed_jsonl () {
  local dir="$1"
  local out="$dir/missed.jsonl"
  tail -n +2 "$dir/detail.csv" | awk -F, '$2=="missed"{print $1}' \
    | jq -R -c '{query: ., label:"attack"}' > "$out"
  echo "$out"
}

show_summary () {
  local dir="$1"
  echo; echo "=== SUMMARY ($dir) ==="
  cat "$dir/summary.txt"
  echo
}

retrain_on_rocky () {
  local missed="$1"
  echo "[*] Upload missed to Rocky..."
  "${SCP[@]}" "$missed" "${SSH_USER}@${ROCKY_IP}:${PROJECT_DIR}/missed.jsonl"
  echo "[*] Retrain on Rocky & restart..."
  "${SSH[@]}" "${SSH_USER}@${ROCKY_IP}" bash -lc "
    set -euo pipefail
    cd '$PROJECT_DIR'
    cp -a train.jsonl train.\$(date +%F-%H%M).bak
    jq -c . missed.jsonl >/dev/null
    cat missed.jsonl >> train.jsonl
    python3 train_model.py
    pkill -f app.py || true
    nohup python3 app.py > /root/app.log 2>&1 &
    sleep 2
    ss -ltn sport=:${API_PORT} || true
  "
}

# ---------- Main ----------
BASE=$(run_attack)
show_summary "$BASE"

MISSED_JSONL=$(make_missed_jsonl "$BASE")
MISSED_N=$(wc -l < "$MISSED_JSONL" | tr -d ' ')
echo "[*] missed count: $MISSED_N"

if [[ "$MISSED_N" -eq 0 ]]; then
  echo "[*] Nothing to retrain. Done."
  exit 0
fi

retrain_on_rocky "$MISSED_JSONL"

AFTER=$(run_attack)
show_summary "$AFTER"
echo "[*] Completed."
