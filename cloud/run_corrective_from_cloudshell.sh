#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
VM_NAME="${VM_NAME:-tascan-experiment}"
ZONE="${ZONE:-asia-south1-a}"

if [ -z "$PROJECT_ID" ] || [ "$PROJECT_ID" = "(unset)" ]; then
  echo "ERROR: Set the Google Cloud project first: gcloud config set project YOUR_PROJECT_ID" >&2
  exit 2
fi

echo "Project: $PROJECT_ID"
echo "VM:      $VM_NAME"
echo "Zone:    $ZONE"

STATUS=$(gcloud compute instances describe "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --format='value(status)' 2>/dev/null || true)
if [ -z "$STATUS" ]; then
  echo "ERROR: Existing VM $VM_NAME not found in $ZONE" >&2
  exit 3
fi
if [ "$STATUS" != "RUNNING" ]; then
  gcloud compute instances start "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet
fi

for i in $(seq 1 48); do
  if gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --command='echo ready' --quiet >/dev/null 2>&1; then break; fi
  sleep 5
done

gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command='rm -rf "$HOME/tascan_corrective_patch" && mkdir -p "$HOME/tascan_corrective_patch/src/tascan" "$HOME/tascan_corrective_patch/scripts"'

gcloud compute scp "$SCRIPT_DIR/patch/src/tascan/sqlcassandra.py" \
  "$VM_NAME:~/tascan_corrective_patch/src/tascan/sqlcassandra.py" --project="$PROJECT_ID" --zone="$ZONE" --quiet
gcloud compute scp "$SCRIPT_DIR/patch/scripts/run_cap_experiment_corrected.sh" \
  "$VM_NAME:~/tascan_corrective_patch/scripts/run_cap_experiment_corrected.sh" --project="$PROJECT_ID" --zone="$ZONE" --quiet
gcloud compute scp "$SCRIPT_DIR/remote_corrective_run.sh" \
  "$VM_NAME:~/remote_corrective_run.sh" --project="$PROJECT_ID" --zone="$ZONE" --quiet

echo "Running targeted correction on existing VM..."
gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command='chmod +x "$HOME/remote_corrective_run.sh" "$HOME/tascan_corrective_patch/scripts/run_cap_experiment_corrected.sh"; "$HOME/remote_corrective_run.sh" | tee "$HOME/tascan_corrective.log"'

REMOTE_RESULT=$(gcloud compute ssh "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet --command='ls -1t "$HOME"/tascan_corrected_results_*.zip 2>/dev/null | head -n 1')
if [ -z "$REMOTE_RESULT" ]; then
  echo "ERROR: Corrected results ZIP not found. VM left running. Inspect ~/tascan_corrective.log on the VM." >&2
  exit 4
fi

gcloud compute scp "$VM_NAME:$REMOTE_RESULT" "$SCRIPT_DIR/" --project="$PROJECT_ID" --zone="$ZONE" --quiet
LOCAL_RESULT="$SCRIPT_DIR/$(basename "$REMOTE_RESULT")"
echo "Corrected result downloaded to: $LOCAL_RESULT"

echo "Stopping VM to reduce charges..."
gcloud compute instances stop "$VM_NAME" --project="$PROJECT_ID" --zone="$ZONE" --quiet

echo "DONE"
echo "Upload this corrected ZIP to ChatGPT: $LOCAL_RESULT"
