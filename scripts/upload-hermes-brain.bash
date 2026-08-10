#!/bin/bash
# ================================================================
# Hermes Brain Backup Uploader to Dropbox (via rclone)
# Dynamic timeout based on file size @ 100 Mbit/s
# ================================================================
#
# Dropbox Backups/Hermes:
#  - https://www.dropbox.com/scl/fo/kdyye2y709rf3hd2wpszt/AIATDiFQvaNG1-GEI0iL6fw?rlkey=7wyzjcleh7g6f599dzy2j1v4z&st=648hb5px&dl=0
#

set -o pipefail

REMOTE="dropbox"
DEST_DIR="Backups/Hermes"
BACKUP_FILE="${1:-}"

if [[ -z "$BACKUP_FILE" || ! -f "$BACKUP_FILE" ]]; then
    echo "ERROR: Usage: $0 <path-to-hermes-brain-*.tar.gz>" >&2
    exit 1
fi

# Get file size in bytes
FILE_SIZE_BYTES=$(stat -c %s "$BACKUP_FILE" 2>/dev/null || stat -f %z "$BACKUP_FILE")
FILE_SIZE_MB=$(( FILE_SIZE_BYTES / 1048576 ))

# 100 Mbit/s = 12.5 MB/s theoretical
BASE_SPEED_MBPS=12.5
EXPECTED_SECONDS=$(( FILE_SIZE_MB / BASE_SPEED_MBPS + 30 ))   # +30s base buffer

# Generous real-world buffer (2.5x)
TIMEOUT_SECONDS=$(( EXPECTED_SECONDS * 5 / 2 ))

echo "=== Starting upload of $(basename "$BACKUP_FILE") ($(numfmt --to=iec-i "$FILE_SIZE_BYTES")) ==="
echo "Estimated time at 100 Mbit/s: ~${EXPECTED_SECONDS}s | Using timeout: ${TIMEOUT_SECONDS}s"

# Upload with dynamic timeout
timeout "${TIMEOUT_SECONDS}s" rclone copy \
    --progress \
    --stats-one-line \
    --transfers 8 \
    --checkers 16 \
    --contimeout 30s \
    --timeout 120s \
    "$BACKUP_FILE" \
    "${REMOTE}:${DEST_DIR}/" 2>&1 | tee /tmp/hermes-upload.log

UPLOAD_EXIT=$?

if [[ $UPLOAD_EXIT -eq 124 ]]; then
    echo "TIMEOUT: Upload exceeded calculated timeout of ${TIMEOUT_SECONDS} seconds." | tee /dev/stdout
    echo "ERROR: Upload timed out. File size: ${FILE_SIZE_MB} MiB @ 100 Mbit/s." >&2
    echo "Last 30 lines of log:" >&2
    tail -30 /tmp/hermes-upload.log >&2
    exit 2

elif [[ $UPLOAD_EXIT -ne 0 ]]; then
    echo "ERROR: rclone upload failed with exit code $UPLOAD_EXIT" >&2
    echo "Last 30 lines of log:" >&2
    tail -30 /tmp/hermes-upload.log >&2
    exit 1

else
    echo "SUCCESS: Hermes Brain backup uploaded to Dropbox." | tee /dev/stdout
    rm -f /tmp/hermes-upload.log
    exit 0
fi
