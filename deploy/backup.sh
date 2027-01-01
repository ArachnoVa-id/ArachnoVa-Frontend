#!/usr/bin/env bash
# Nightly backup of the arachnova.id CMS to Cloudflare R2, run by cron on the host that serves the site:
#   30 2 * * * /opt/arachnova/backup.sh >> /opt/arachnova/backup.log 2>&1
#
#   daily/YYYY-MM-DD.tgz  data/ + .env + docker-compose.yml (small); a lifecycle rule deletes them after 30 days
#   uploads/              mirror of uploads/; files removed locally are kept 30 days under uploads-deleted/
#
# Credentials come from /opt/arachnova/backup.env (chmod 600, never in git):
# R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY, an R2 token with write on arachnova-web-backups only.
# rclone runs from its official image, so nothing is installed on the host.
set -euo pipefail

APP_DIR=/opt/arachnova
BUCKET=arachnova-web-backups
ENV_FILE=$APP_DIR/backup.env

if [ ! -r "$ENV_FILE" ]; then
	echo "$(date -u +%FT%TZ) backup: $ENV_FILE missing - nothing done" >&2
	exit 1
fi
# shellcheck disable=SC1090
. "$ENV_FILE"
: "${R2_ACCOUNT_ID:?}" "${R2_ACCESS_KEY_ID:?}" "${R2_SECRET_ACCESS_KEY:?}"

rclone() {
	docker run --rm -i -v "$APP_DIR:/src:ro" \
		-e RCLONE_CONFIG_R2_TYPE=s3 \
		-e RCLONE_CONFIG_R2_PROVIDER=Cloudflare \
		-e RCLONE_CONFIG_R2_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" \
		-e RCLONE_CONFIG_R2_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY" \
		-e RCLONE_CONFIG_R2_ENDPOINT="https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com" \
		-e RCLONE_CONFIG_R2_NO_CHECK_BUCKET=true \
		rclone/rclone:latest "$@"
}

day=$(date -u +%F)
# .env is root-only; tar runs as root so it is included.
sudo tar -C "$APP_DIR" -czf - data .env docker-compose.yml | rclone rcat "r2:$BUCKET/daily/$day.tgz"
size=$(rclone size --json "r2:$BUCKET/daily/$day.tgz" | sed -n 's/.*"bytes":\([0-9]*\).*/\1/p')
if [ "${size:-0}" -lt 1000 ]; then
	echo "$(date -u +%FT%TZ) backup: daily/$day.tgz is only ${size:-0} bytes" >&2
	exit 1
fi

rclone sync /src/uploads "r2:$BUCKET/uploads" --backup-dir "r2:$BUCKET/uploads-deleted/$day" --fast-list

echo "$(date -u +%FT%TZ) backup: ok daily/$day.tgz ($size bytes), uploads synced"
