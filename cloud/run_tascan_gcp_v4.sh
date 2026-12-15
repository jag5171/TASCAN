#!/usr/bin/env bash
set -Eeuo pipefail

# TASCAN Google Cloud v4 automation.
# Run with no arguments from Google Cloud Shell.
# Internal mode: --remote-run <zip> runs the experiment suite on the VM.

SCRIPT_BASENAME="$(basename "$0")"

remote_run() {
  local ZIP_PATH="${1:-$PWD/tascan_experiment_kit.zip}"
  OWNER="${SUDO_USER:-$USER}"
  OWNER_HOME="$(getent passwd "$OWNER" | cut -d: -f6)"
  WORK_ROOT="${WORK_ROOT:-$OWNER_HOME/tascan-auto}"
  PROJECT_DIR="$WORK_ROOT/tascan_experiment_kit"
  STAMP="$(date +%Y%m%d_%H%M%S)"
  LOG_DIR="$WORK_ROOT/logs"
  RESULT_ZIP="$OWNER_HOME/tascan_results_${STAMP}.zip"

  if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: --remote-run must be executed with sudo."
    exit 2
  fi
  if [ ! -f "$ZIP_PATH" ]; then
    echo "ERROR: ZIP not found: $ZIP_PATH"
    exit 2
  fi

  mkdir -p "$WORK_ROOT" "$LOG_DIR"
  exec > >(tee -a "$LOG_DIR/tascan_full_run_${STAMP}.log") 2>&1

  step() { printf '\n\n========== %s ==========\n' "$1"; }
  wait_for() {
    local label="$1"; shift
    local attempts="$1"; shift
    local sleep_s="$1"; shift
    local command="$*"
    local i
    for i in $(seq 1 "$attempts"); do
      if bash -lc "$command" >/dev/null 2>&1; then
        echo "$label is ready."
        return 0
      fi
      echo "Waiting for $label ($i/$attempts)..."
      sleep "$sleep_s"
    done
    echo "ERROR: Timed out waiting for $label"
    return 1
  }

  package_partial() {
    local rc=$?
    local pd="${PROJECT_DIR:-}"
    local oh="${OWNER_HOME:-/tmp}"
    local own="${OWNER:-root}"
    local stamp="${STAMP:-unknown}"
    if [ "$rc" -ne 0 ] && [ -n "$pd" ] && [ -d "$pd" ]; then
      echo "Run failed with exit code $rc. Packaging available partial evidence..."
      cd "$pd" || true
      mkdir -p results/environment || true
      docker compose ps > results/environment/docker_compose_ps_failure.txt 2>&1 || true
      docker compose logs --tail=300 > results/environment/docker_compose_logs_failure.txt 2>&1 || true
      zip -qr "$oh/tascan_partial_results_${stamp}.zip" results config paper README.md docker-compose.yml docker-compose.override.yml Makefile MANIFEST.md 2>/dev/null || true
      chown "$own:$own" "$oh/tascan_partial_results_${stamp}.zip" 2>/dev/null || true
      echo "Partial package: $oh/tascan_partial_results_${stamp}.zip"
    fi
    return "$rc"
  }
  trap package_partial EXIT

  step "1/12 Install required packages"
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl unzip zip make jq htop sysstat

  step "2/12 Install Docker Engine if needed"
  if ! command -v docker >/dev/null 2>&1; then
    curl -fsSL https://get.docker.com -o /tmp/get-docker.sh
    sh /tmp/get-docker.sh
  fi
  systemctl enable --now docker
  docker version --format 'Docker Engine: {{.Server.Version}}'
  docker compose version

  step "3/12 Reset previous failed run and extract TASCAN ZIP"
  if [ -f "$PROJECT_DIR/docker-compose.yml" ]; then
    echo "Removing containers and volumes from any previous incomplete run..."
    (cd "$PROJECT_DIR" && docker compose down -v --remove-orphans) || true
  fi
  rm -rf "$PROJECT_DIR"
  unzip -q "$ZIP_PATH" -d "$WORK_ROOT"
  cd "$PROJECT_DIR"
  chmod +x scripts/*.sh
  mkdir -p data/raw results results/environment

  # Cassandra 5 auto-sizes JVM memory from the visible host RAM. With three
  # containers on one VM this can make later nodes fail to start/join.
  # Cap each Cassandra JVM and container for a reproducible 3-node lab cluster.
  cat > docker-compose.override.yml <<'YAML'
services:
  cassandra1:
    environment:
      MAX_HEAP_SIZE: 2G
      MAX_DIRECT_MEMORY_SIZE: 1G
      MALLOC_ARENA_MAX: "4"
      CASSANDRA_NUM_TOKENS: "16"
    mem_limit: 4g
  cassandra2:
    environment:
      MAX_HEAP_SIZE: 2G
      MAX_DIRECT_MEMORY_SIZE: 1G
      MALLOC_ARENA_MAX: "4"
      CASSANDRA_NUM_TOKENS: "16"
    mem_limit: 4g
  cassandra3:
    environment:
      MAX_HEAP_SIZE: 2G
      MAX_DIRECT_MEMORY_SIZE: 1G
      MALLOC_ARENA_MAX: "4"
      CASSANDRA_NUM_TOKENS: "16"
    mem_limit: 4g
YAML

  step "4/12 Capture environment metadata"
  uname -a > results/environment/uname.txt || true
  lscpu > results/environment/cpu.txt || true
  free -h > results/environment/memory.txt || true
  df -h > results/environment/disk.txt || true
  docker --version > results/environment/docker.txt || true
  docker compose version > results/environment/docker_compose.txt || true

  step "5/12 Pull images, build runner, start PostgreSQL + MongoDB"
  docker compose pull postgres mongo1 mongo2 mongo3 cassandra1 cassandra2 cassandra3
  docker compose build runner
  docker compose up -d postgres mongo1 mongo2 mongo3

  wait_for "PostgreSQL" 60 5 "docker exec tascan-postgres pg_isready -U tascan -d olist"
  wait_for "MongoDB node 1" 60 3 "docker exec tascan-mongo1 mongosh --quiet --eval 'db.adminCommand({ping:1}).ok' | grep -q '1'"
  wait_for "MongoDB node 2" 60 3 "docker exec tascan-mongo2 mongosh --quiet --eval 'db.adminCommand({ping:1}).ok' | grep -q '1'"
  wait_for "MongoDB node 3" 60 3 "docker exec tascan-mongo3 mongosh --quiet --eval 'db.adminCommand({ping:1}).ok' | grep -q '1'"

  echo "Initializing MongoDB replica set explicitly..."
  if ! docker exec tascan-mongo1 mongosh --quiet --eval 'try { print(rs.status().ok) } catch (e) { quit(2) }' 2>/dev/null | grep -q '1'; then
    docker exec tascan-mongo1 mongosh --quiet --eval 'rs.initiate({_id:"rs0",members:[{_id:0,host:"mongo1:27017",priority:2},{_id:1,host:"mongo2:27017",priority:1},{_id:2,host:"mongo3:27017",priority:1}]})'
  fi
  wait_for "MongoDB primary" 60 3 "docker exec tascan-mongo1 mongosh --quiet --eval 'db.hello().primary' | grep -q 'mongo'"
  docker exec tascan-mongo1 mongosh --quiet --eval 'rs.status().members.map(m => ({name:m.name,state:m.stateStr}))' \
    | tee results/environment/mongo_initial_status.txt

  step "6/12 Start and wait for 3-node Cassandra cluster (memory-capped, sequential join)"
  docker compose up -d cassandra1
  wait_for "Cassandra node 1 CQL" 120 5 "docker exec tascan-cassandra1 cqlsh -e 'DESCRIBE CLUSTER'"

  echo "Starting Cassandra node 2 only after node 1 is accepting CQL..."
  docker compose up -d cassandra2
  CASS2_OK=0
  for i in $(seq 1 120); do
    STATUS="$(docker exec tascan-cassandra1 nodetool status 2>/dev/null || true)"
    COUNT="$(printf '%s\n' "$STATUS" | grep -c '^UN' || true)"
    echo "Waiting for Cassandra node 2 to join: $COUNT/2 Up/Normal ($i/120)"
    if [ "$COUNT" -ge 2 ]; then CASS2_OK=1; break; fi
    if [ "$(docker inspect -f '{{.State.Running}}' tascan-cassandra2 2>/dev/null || echo false)" != "true" ]; then
      echo "Cassandra node 2 is not running. Recent log:"
      docker logs tascan-cassandra2 --tail 120 || true
      break
    fi
    sleep 5
  done
  if [ "$CASS2_OK" -ne 1 ]; then
    echo "ERROR: Cassandra node 2 did not join node 1."
    docker inspect tascan-cassandra2 --format='status={{.State.Status}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' || true
    docker logs tascan-cassandra2 --tail 200 || true
    exit 3
  fi

  echo "Starting Cassandra node 3 only after nodes 1 and 2 are Up/Normal..."
  docker compose up -d cassandra3
  CASS3_OK=0
  for i in $(seq 1 120); do
    STATUS="$(docker exec tascan-cassandra1 nodetool status 2>/dev/null || true)"
    COUNT="$(printf '%s\n' "$STATUS" | grep -c '^UN' || true)"
    echo "Waiting for Cassandra node 3 to join: $COUNT/3 Up/Normal ($i/120)"
    if [ "$COUNT" -ge 3 ]; then CASS3_OK=1; break; fi
    if [ "$(docker inspect -f '{{.State.Running}}' tascan-cassandra3 2>/dev/null || echo false)" != "true" ]; then
      echo "Cassandra node 3 is not running. Recent log:"
      docker logs tascan-cassandra3 --tail 120 || true
      break
    fi
    sleep 5
  done

  STATUS="$(docker exec tascan-cassandra1 nodetool status 2>/dev/null || true)"
  printf '%s\n' "$STATUS" | tee results/environment/cassandra_initial_status.txt
  docker inspect tascan-cassandra1 tascan-cassandra2 tascan-cassandra3 \
    --format='{{.Name}} status={{.State.Status}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' \
    | tee results/environment/cassandra_container_states.txt || true
  free -h | tee results/environment/memory_after_cassandra_start.txt || true

  if [ "$CASS3_OK" -ne 1 ]; then
    echo "ERROR: Cassandra cluster did not reach 3 Up/Normal nodes."
    docker logs tascan-cassandra2 --tail 200 > results/environment/cassandra2_failure.log 2>&1 || true
    docker logs tascan-cassandra3 --tail 200 > results/environment/cassandra3_failure.log 2>&1 || true
    exit 3
  fi

  step "7/12 Download Olist Kaggle dataset"
  if ! docker compose run --rm runner python scripts/download_olist.py; then
    echo "ERROR: Olist download failed. If Kaggle requests authentication, configure it on the VM and rerun."
    exit 4
  fi
  ls -lh data/raw | tee results/environment/dataset_files.txt

  step "8/12 Load identical Olist data"
  make load-pg
  make load-mongo
  make load-cassandra

  step "9/12 Run tests, equivalence and ACID/isolation"
  make clean-results || true
  make test | tee results/test_output.log
  make equivalence
  make acid

  step "10/12 Run healthy-state performance experiments"
  make perf-pg
  make perf-mongo
  make perf-cassandra

  step "11/12 Run MongoDB primary-failure and CAP experiments"
  local BEFORE_PRIMARY AFTER_PRIMARY
  BEFORE_PRIMARY="$(docker exec tascan-mongo1 mongosh --quiet --eval 'db.hello().primary' 2>/dev/null | tail -n 1 | tr -d '\r' || true)"
  printf 'phase,primary\nbefore,%s\n' "$BEFORE_PRIMARY" > results/mongo_primary_failure.csv
  scripts/restart_mongo_primary.sh || true
  sleep 15
  AFTER_PRIMARY="$(docker exec tascan-mongo1 mongosh --quiet --eval 'db.hello().primary' 2>/dev/null | tail -n 1 | tr -d '\r' || true)"
  printf 'after,%s\n' "$AFTER_PRIMARY" >> results/mongo_primary_failure.csv
  docker exec tascan-mongo1 mongosh --quiet --eval 'rs.status().members.map(m => ({name:m.name,state:m.stateStr}))' \
    > results/mongo_status_after_primary_restart.txt || true

  make cap
  make summarize

  step "12/12 Package experiment evidence"
  docker compose ps > results/environment/docker_compose_ps.txt || true
  docker compose images > results/environment/docker_images.txt || true
  free -h > results/environment/memory_after.txt || true

  zip -qr "$RESULT_ZIP" results config paper README.md docker-compose.yml docker-compose.override.yml Makefile MANIFEST.md
  chown -R "$OWNER:$OWNER" "$WORK_ROOT" || true
  chown "$OWNER:$OWNER" "$RESULT_ZIP" || true

  trap - EXIT
  echo
  echo "============================================================"
  echo "TASCAN AUTOMATIC RUN COMPLETED"
  echo "============================================================"
  echo "Raw results   : $PROJECT_DIR/results"
  echo "Download file : $RESULT_ZIP"
  echo "Run log       : $LOG_DIR/tascan_full_run_${STAMP}.log"
  echo "Note: E9 dataset scaling and E10 formal ablation are not executable targets in this kit."
}

if [ "${1:-}" = "--remote-run" ]; then
  shift
  remote_run "${1:-$PWD/tascan_experiment_kit.zip}"
  exit $?
fi

# ---------------- Cloud Shell orchestration ----------------
command -v gcloud >/dev/null 2>&1 || {
  echo "ERROR: gcloud CLI was not found. Run this from Google Cloud Shell."
  exit 2
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ZIP_PATH="${TASCAN_ZIP:-$SCRIPT_DIR/tascan_experiment_kit.zip}"
SCRIPT_PATH="$(readlink -f "$0")"
VM_NAME="${VM_NAME:-tascan-experiment}"
ZONE="${ZONE:-asia-south1-a}"
MACHINE_TYPE="${MACHINE_TYPE:-e2-standard-8}"
DISK_SIZE="${DISK_SIZE:-100GB}"
AUTO_STOP="${AUTO_STOP:-yes}"

if [ ! -f "$ZIP_PATH" ]; then
  echo "ERROR: Embedded experiment ZIP not found: $ZIP_PATH"
  exit 2
fi

ACTIVE_ACCOUNT="$(gcloud config get-value account 2>/dev/null || true)"
echo "Active Google account: ${ACTIVE_ACCOUNT:-unknown}"
echo

PROJECT_ID="${PROJECT_ID:-}"
if [ -z "$PROJECT_ID" ]; then
  CURRENT_PROJECT="$(gcloud config get-value project 2>/dev/null || true)"
  if [ -n "$CURRENT_PROJECT" ] && [ "$CURRENT_PROJECT" != "(unset)" ] && [ "$CURRENT_PROJECT" != "tascan-research-2026" ]; then
    PROJECT_ID="$CURRENT_PROJECT"
  fi
fi

if [ -z "$PROJECT_ID" ]; then
  echo "Accessible Google Cloud projects:"
  gcloud projects list --format='table(projectId,name,lifecycleState)' || true
  echo
  read -r -p "Enter the exact PROJECT_ID you created for TASCAN: " PROJECT_ID
fi

if ! [[ "$PROJECT_ID" =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]]; then
  echo "ERROR: '$PROJECT_ID' does not look like a valid Google Cloud project ID."
  echo "Project IDs must be 6-30 characters, start with a lowercase letter, and use lowercase letters, digits, or hyphens."
  exit 2
fi

if ! gcloud projects describe "$PROJECT_ID" --format='value(projectId)' >/dev/null 2>&1; then
  echo "ERROR: Project '$PROJECT_ID' was not found or the active account has no permission to access it."
  echo "Available projects for this account:"
  gcloud projects list --format='table(projectId,name,lifecycleState)' || true
  exit 3
fi

gcloud config set project "$PROJECT_ID" >/dev/null

BILLING_ENABLED="$(gcloud billing projects describe "$PROJECT_ID" --format='value(billingEnabled)' 2>/dev/null || true)"
if [ "$BILLING_ENABLED" != "True" ] && [ "$BILLING_ENABLED" != "true" ]; then
  echo
  echo "ERROR: Billing is not enabled for project '$PROJECT_ID', or this account cannot verify it."
  echo "Open Google Cloud Console -> Billing -> My projects and link an active billing account to this project."
  echo "Then rerun this script."
  echo
  echo "Billing accounts visible to your account:"
  gcloud billing accounts list --format='table(name,displayName,open)' 2>/dev/null || true
  exit 4
fi

echo
printf '%s\n' "============================================================" \
  "TASCAN GOOGLE CLOUD AUTOMATION v4" \
  "============================================================" \
  "Project : $PROJECT_ID" \
  "VM      : $VM_NAME" \
  "Zone    : $ZONE" \
  "Machine : $MACHINE_TYPE" \
  "Disk    : $DISK_SIZE pd-balanced" \
  "Auto-stop after success: $AUTO_STOP" \
  "============================================================"
echo "This creates billable Compute Engine resources. The VM is stopped after success when AUTO_STOP=yes."
echo

read -r -p "Continue and create/start the experiment VM? [y/N]: " ANSWER
case "$ANSWER" in
  y|Y|yes|YES) ;;
  *) echo "Cancelled. No VM was created by this run."; exit 0 ;;
esac

echo "[1/8] Enable Compute Engine API"
gcloud services enable compute.googleapis.com --project="$PROJECT_ID"

echo "[2/8] Create or start VM"
if gcloud compute instances describe "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" >/dev/null 2>&1; then
  STATUS="$(gcloud compute instances describe "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --format='value(status)')"
  echo "Existing VM status: $STATUS"
  if [ "$STATUS" != "RUNNING" ]; then
    gcloud compute instances start "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet
  fi
else
  gcloud compute instances create "$VM_NAME" \
    --project="$PROJECT_ID" \
    --zone="$ZONE" \
    --machine-type="$MACHINE_TYPE" \
    --image-project=ubuntu-os-cloud \
    --image-family=ubuntu-2404-lts-amd64 \
    --boot-disk-size="$DISK_SIZE" \
    --boot-disk-type=pd-balanced \
    --quiet
fi

echo "[3/8] Wait for SSH"
SSH_OK=0
for i in $(seq 1 48); do
  if gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" \
       --command='echo SSH_READY' --quiet >/dev/null 2>&1; then
    SSH_OK=1
    break
  fi
  echo "Waiting for SSH ($i/48)..."
  sleep 5
done
if [ "$SSH_OK" -ne 1 ]; then
  echo "ERROR: Could not connect to the VM over SSH. VM left running for diagnosis."
  exit 5
fi

echo "[4/8] Upload experiment ZIP and automation script"
REMOTE_SCRIPT_NAME="tascan_gcp_runner_v4.sh"
TMP_SCRIPT_COPY="$SCRIPT_DIR/$REMOTE_SCRIPT_NAME"
cp "$SCRIPT_PATH" "$TMP_SCRIPT_COPY"
trap 'rm -f "$TMP_SCRIPT_COPY"' EXIT

gcloud compute scp "$ZIP_PATH" "$TMP_SCRIPT_COPY" \
  "$VM_NAME:~/" --project="$PROJECT_ID" --zone="$ZONE" --quiet

rm -f "$TMP_SCRIPT_COPY"
trap - EXIT

echo "[5/8] Start experiments in background"
gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command="cat > \"\$HOME/tascan_remote_launcher.sh\" <<'REMOTE_EOF'
#!/usr/bin/env bash
set +e
rm -f \"\$HOME/tascan_run.success\" \"\$HOME/tascan_run.failed\"
sudo bash \"\$HOME/$REMOTE_SCRIPT_NAME\" --remote-run \"\$HOME/tascan_experiment_kit.zip\" > \"\$HOME/tascan_remote.log\" 2>&1
rc=\$?
if [ \"\$rc\" -eq 0 ]; then touch \"\$HOME/tascan_run.success\"; else printf '%s\\n' \"\$rc\" > \"\$HOME/tascan_run.failed\"; fi
exit \"\$rc\"
REMOTE_EOF
chmod +x \"\$HOME/tascan_remote_launcher.sh\"
nohup \"\$HOME/tascan_remote_launcher.sh\" >/dev/null 2>&1 < /dev/null &
echo REMOTE_RUN_STARTED"

echo "[6/8] Monitor remote experiment"
while true; do
  STATE="$(gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command='if [ -f "$HOME/tascan_run.success" ]; then echo SUCCESS; elif [ -f "$HOME/tascan_run.failed" ]; then echo FAILED:$(cat "$HOME/tascan_run.failed"); else echo RUNNING; fi' 2>/dev/null || echo SSH_RETRY)"
  case "$STATE" in
    SUCCESS*)
      echo "Remote experiments completed successfully."
      break
      ;;
    FAILED*)
      echo "Remote experiment failed: $STATE"
      echo "Recent remote log:"
      gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command='tail -n 100 "$HOME/tascan_remote.log"' || true
      echo "The VM has been left RUNNING for troubleshooting."
      exit 6
      ;;
    *)
      echo "Status: $STATE"
      gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command='tail -n 8 "$HOME/tascan_remote.log" 2>/dev/null || true' || true
      sleep 45
      ;;
  esac
done

echo "[7/8] Download final results ZIP to Cloud Shell"
REMOTE_RESULT="$(gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command='ls -1t "$HOME"/tascan_results_*.zip 2>/dev/null | head -n1')"
if [ -z "$REMOTE_RESULT" ]; then
  echo "ERROR: Remote run reported success but no final results ZIP was found. VM left running."
  exit 7
fi
LOCAL_RESULT="$SCRIPT_DIR/$(basename "$REMOTE_RESULT")"
gcloud compute scp "$VM_NAME:$REMOTE_RESULT" "$LOCAL_RESULT" --project="$PROJECT_ID" --zone="$ZONE" --quiet

echo "Results downloaded: $LOCAL_RESULT"

if [ "$AUTO_STOP" = "yes" ]; then
  echo "[8/8] Stop VM to reduce compute charges"
  gcloud compute instances stop "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet
else
  echo "[8/8] VM left running because AUTO_STOP=$AUTO_STOP"
fi

echo
echo "============================================================"
echo "AUTOMATION FINISHED"
echo "============================================================"
echo "Project : $PROJECT_ID"
echo "VM      : $VM_NAME"
echo "Zone    : $ZONE"
echo "Results : $LOCAL_RESULT"
echo
echo "Download the results ZIP from Cloud Shell and upload it to ChatGPT for analysis."
