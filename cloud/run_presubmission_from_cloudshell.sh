#!/usr/bin/env bash
set -Eeuo pipefail
VM="${VM:-tascan-experiment}"
PROJECT="${PROJECT:-$(gcloud config get-value project 2>/dev/null)}"
if [ -z "$PROJECT" ] || [ "$PROJECT" = "(unset)" ]; then echo "Set a Google Cloud project first." >&2; exit 2; fi
ZONE="${ZONE:-$(gcloud compute instances list --project "$PROJECT" --filter="name=$VM" --format='value(zone.basename())' | head -n1)}"
if [ -z "$ZONE" ]; then echo "VM $VM not found in project $PROJECT" >&2; exit 2; fi
HERE="$(cd "$(dirname "$0")" && pwd)"
echo "Project: $PROJECT"
echo "VM:      $VM"
echo "Zone:    $ZONE"
echo "Starting existing VM..."
gcloud compute instances start "$VM" --zone "$ZONE" --project "$PROJECT" >/dev/null
for i in $(seq 1 60); do
  if gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command='echo SSH_OK' 2>/dev/null | grep -q SSH_OK; then break; fi
  sleep 5
done
REMOTE_HOME=$(gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command='printf %s "$HOME"' 2>/dev/null | tail -n1)
echo "Uploading validation patch (clean v4 replacement)..."
gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command="rm -rf '$REMOTE_HOME/tascan_presubmission_patch'; mkdir -p '$REMOTE_HOME/tascan_presubmission_patch'" >/dev/null
gcloud compute scp --recurse "$HERE/patch/src" "$HERE/patch/scripts" "$VM:$REMOTE_HOME/tascan_presubmission_patch/" --zone "$ZONE" --project "$PROJECT" >/dev/null
gcloud compute scp "$HERE/remote_presubmission_run.sh" "$VM:$REMOTE_HOME/remote_presubmission_run.sh" --zone "$ZONE" --project "$PROJECT" >/dev/null

echo "Running replicated performance and durability/failover validation..."
# Keep the SSH call attached so failures are immediately visible.
gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command="chmod +x '$REMOTE_HOME/remote_presubmission_run.sh'; REPEATS='${REPEATS:-10}' OPS='${OPS:-2000}' PG_ROUNDS='${PG_ROUNDS:-20}' MONGO_ROUNDS='${MONGO_ROUNDS:-20}' CASS_ROUNDS='${CASS_ROUNDS:-5}' '$REMOTE_HOME/remote_presubmission_run.sh' | tee '$REMOTE_HOME/tascan_presubmission.log'"

RESULT=$(gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command="ls -1t '$REMOTE_HOME'/tascan_presubmission_results_*.zip 2>/dev/null | head -n1" | tail -n1)
if [ -z "$RESULT" ]; then echo "ERROR: result ZIP not found. VM left running; inspect $REMOTE_HOME/tascan_presubmission.log" >&2; exit 4; fi
LOCAL="$HERE/$(basename "$RESULT")"
gcloud compute scp "$VM:$RESULT" "$LOCAL" --zone "$ZONE" --project "$PROJECT" >/dev/null
echo "Result downloaded: $LOCAL"
echo "Stopping VM..."
gcloud compute instances stop "$VM" --zone "$ZONE" --project "$PROJECT" >/dev/null
echo "DONE"
