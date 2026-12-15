#!/usr/bin/env bash
set -Eeuo pipefail
VM="${VM:-tascan-experiment}"
PROJECT="${PROJECT:-$(gcloud config get-value project 2>/dev/null)}"
ZONE="${ZONE:-$(gcloud compute instances list --project "$PROJECT" --filter="name=$VM" --format='value(zone.basename())' | head -n1)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
[ -n "$ZONE" ] || { echo "VM $VM not found" >&2; exit 2; }
gcloud compute instances start "$VM" --zone "$ZONE" --project "$PROJECT" >/dev/null || true
for i in $(seq 1 60); do gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command='echo SSH_OK' 2>/dev/null | grep -q SSH_OK && break; sleep 5; done
REMOTE_HOME=$(gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command='printf %s "$HOME"' 2>/dev/null | tail -n1)
echo "Uploading clean resume patch..."
gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command="rm -rf '$REMOTE_HOME/tascan_presubmission_resume_patch'; mkdir -p '$REMOTE_HOME/tascan_presubmission_resume_patch'" >/dev/null
gcloud compute scp --recurse "$HERE/patch/src" "$HERE/patch/scripts" "$VM:$REMOTE_HOME/tascan_presubmission_resume_patch/" --zone "$ZONE" --project "$PROJECT" >/dev/null
gcloud compute scp "$HERE/remote_resume_run.sh" "$VM:$REMOTE_HOME/remote_resume_run.sh" --zone "$ZONE" --project "$PROJECT" >/dev/null
echo "Resuming after completed PostgreSQL replicated trials..."
gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command="chmod +x '$REMOTE_HOME/remote_resume_run.sh'; REPEATS='${REPEATS:-10}' OPS='${OPS:-2000}' PG_ROUNDS='${PG_ROUNDS:-20}' MONGO_ROUNDS='${MONGO_ROUNDS:-20}' CASS_ROUNDS='${CASS_ROUNDS:-5}' '$REMOTE_HOME/remote_resume_run.sh' 2>&1 | tee '$REMOTE_HOME/tascan_presubmission_resume.log'"
RESULT=$(gcloud compute ssh "$VM" --zone "$ZONE" --project "$PROJECT" --command="ls -1t '$REMOTE_HOME'/tascan_presubmission_results_*.zip 2>/dev/null | head -n1" | tail -n1)
[ -n "$RESULT" ] || { echo "ERROR: result ZIP not found. VM left running. Inspect $REMOTE_HOME/tascan_presubmission_resume.log" >&2; exit 4; }
LOCAL="$HERE/$(basename "$RESULT")"
gcloud compute scp "$VM:$RESULT" "$LOCAL" --zone "$ZONE" --project "$PROJECT" >/dev/null
echo "Result downloaded: $LOCAL"
echo "Stopping VM..."
gcloud compute instances stop "$VM" --zone "$ZONE" --project "$PROJECT" >/dev/null
echo "DONE"
