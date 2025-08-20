#!/usr/bin/env bash
set -euo pipefail

# ===== 설정 =====
ROCKY_IP="192.168.35.121"
API_PORT="5000"
SSH_USER="root"
SSH_PORT="22"
PROJECT_DIR="/root/sql-secure"

# 공격 스크립트: 확장 버전 + 페이로드 파일 사용
ATTACK_SCRIPT="/root/attack_sqli_ext.sh"
ATTACK_ARGS="/root/payloads_blind_time.txt"

# (키 인증 쓰면) export SSH_KEY="~/.ssh/id_rsa"
SSH_BASE=(ssh -p "$SSH_PORT")
SCP_BASE=(scp -P "$SSH_PORT")
[[ -n "${SSH_KEY:-}" ]] && SSH_BASE+=( -i "$SSH_KEY" ) && SCP_BASE+=( -i "$SSH_KEY" )

# ===== 함수 =====
run_attack () {
  echo "[*] Running attack: $ATTACK_SCRIPT $ATTACK_ARGS"
  bash "$ATTACK_SCRIPT" ${ATTACK_ARGS:+$ATTACK_ARGS} >/dev/null
  LATEST_DIR=$(ls -1dt "$HOME"/sqli_results_* | head -n1)
  [[ -z "${LATEST_DIR:-}" ]] && { echo "[!] no results dir"; exit 2; }
  echo "[*] Latest result dir: $LATEST_DIR"
  echo "$LATEST_DIR"
}

extract_missed () {
  local dir="$1"
  local detail="$dir/detail.csv"
  local missed_txt="$dir/missed.txt"
  local missed_jsonl="$dir/missed.jsonl"

  [[ -s "$detail" ]] || { echo "[!] $detail not found or empty"; return 2; }
  tail -n +2 "$detail" | awk -F, '$2=="missed"{print $1}' > "$missed_txt" || true
  local cnt; cnt=$(wc -l < "$missed_txt" | tr -d ' ')
  echo "[*] Missed count: $cnt"
  [[ "$cnt" -eq 0 ]] && { echo "[*] Nothing to retrain."; return 0; }

  # JSONL 생성 (따옴표 이스케이프)
  awk '{gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); print "{\"query\":\"" $0 "\",\"label\":\"attack\"}"}' "$missed_txt" > "$missed_jsonl"
  echo "$missed_jsonl"
}

retrain_on_rocky () {
  local jsonl="$1"
  echo "[*] Upload missed samples to Rocky: $jsonl"
  "${SCP_BASE[@]}" "$jsonl" "${SSH_USER}@${ROCKY_IP}:${PROJECT_DIR}/missed.jsonl"

  echo "[*] Retrain & restart on Rocky..."
  "${SSH_BASE[@]}" "${SSH_USER}@${ROCKY_IP}" bash -lc "
    set -euo pipefail
    cd '$PROJECT_DIR'
    [[ -f missed.jsonl ]] || { echo 'missed.jsonl not found'; exit 2; }
    cat missed.jsonl >> train.jsonl
    echo '[Rocky] training...'
    python3 train_model.py
    echo '[Rocky] restarting app.py...'
    pkill -f app.py || true
    nohup python3 app.py > /root/app.log 2>&1 &
    sleep 2
    ss -ltn sport = :$API_PORT || true
  "
}

rerun_attack_and_compare () {
  echo "[*] Running attack AFTER retrain..."
  bash "$ATTACK_SCRIPT" ${ATTACK_ARGS:+$ATTACK_ARGS} >/dev/null
  local NEW_DIR; NEW_DIR=$(ls -1dt "$HOME"/sqli_results_* | head -n1)
  local OLD_DIR; OLD_DIR=$(ls -1dt "$HOME"/sqli_results_* | sed -n '2p')

  echo; echo "=== BEFORE ==="
  [[ -f "$OLD_DIR/summary.txt" ]] && cat "$OLD_DIR/summary.txt" || echo "no summary: $OLD_DIR"
  echo; echo "=== AFTER ==="
  cat "$NEW_DIR/summary.txt"
}

# ===== 메인 =====
echo "[*] Using ATTACK_SCRIPT=$ATTACK_SCRIPT"
echo "[*] Using ATTACK_ARGS=$ATTACK_ARGS"
BASE_DIR=$(run_attack)

MISSED_JSONL_PATH="$(extract_missed "$BASE_DIR" || true)"
if [[ -z "${MISSED_JSONL_PATH:-}" || ! -s "$MISSED_JSONL_PATH" ]]; then
  echo "[*] Nothing to retrain. Done."
  exit 0
fi

retrain_on_rocky "$MISSED_JSONL_PATH"
rerun_attack_and_compare
echo "[*] Completed."
