#!/usr/bin/env bash
set -euo pipefail

# fix_vfr_and_sync_gdrive.sh
# Fix TikTok LIVE Center VFR audio/video drift or remux raw FLV/TS captures,
# optionally generate a Whisper transcript, and upload to Google Drive via rclone.
#
# Examples:
#   ./fix_vfr_and_sync_gdrive.sh raw_stream.flv
#   ./fix_vfr_and_sync_gdrive.sh --fix-vfr live_center_download.mp4
#   ./fix_vfr_and_sync_gdrive.sh --whisper medium --rclone-dest "gdrive:TikTok_Live_Archives" raw_stream.flv

FIX_VFR=0
FPS="30"
WHISPER_MODEL=""
RCLONE_DEST=""
INPUT=""

usage() {
  cat <<'EOF'
Usage: fix_vfr_and_sync_gdrive.sh [OPTIONS] <input_video>

Options:
  --fix-vfr              Convert variable frame rate (VFR) video to constant frame rate (CFR)
                         to prevent audio drift in Premiere Pro / CapCut / DaVinci Resolve.
  --fps <num>            Target CFR framerate when --fix-vfr is enabled (default: 30).
  --whisper <model>      Run local whisper CLI (e.g., base, small, medium) to output .txt transcript.
  --rclone-dest <remote> Upload output .mp4 (and .txt if created) to rclone remote folder,
                         e.g. "gdrive:TikTok_Live_Archives/creator_name".
  -h, --help             Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix-vfr)
      FIX_VFR=1
      shift
      ;;
    --fps)
      FPS="${2:-30}"
      shift 2
      ;;
    --whisper)
      WHISPER_MODEL="${2:-medium}"
      shift 2
      ;;
    --rclone-dest)
      RCLONE_DEST="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      INPUT="$1"
      shift
      ;;
  esac
done

if [[ -z "$INPUT" || ! -f "$INPUT" ]]; then
  echo "Error: input video file is required and must exist." >&2
  usage >&2
  exit 1
fi

command -v ffmpeg >/dev/null 2>&1 || {
  echo "Error: ffmpeg is required. Install via 'brew install ffmpeg' or 'apt install ffmpeg'." >&2
  exit 1
}

DIR="$(cd "$(dirname "$INPUT")" && pwd)"
FILE="$(basename "$INPUT")"
STEM="${FILE%.*}"
OUT_MP4="${DIR}/${STEM}_clean.mp4"

if [[ "$FIX_VFR" -eq 1 ]]; then
  echo "[1/3] Converting VFR -> CFR (${FPS}fps) to fix CapCut/Premiere audio drift..."
  ffmpeg -y -i "$INPUT" \
    -vf "fps=${FPS}" -vsync cfr \
    -c:v libx264 -preset fast -crf 18 -pix_fmt yuv420p \
    -c:a copy \
    -movflags +faststart \
    "$OUT_MP4"
else
  echo "[1/3] Lossless remux into faststart MP4..."
  ffmpeg -y -i "$INPUT" \
    -c copy \
    -movflags +faststart \
    "$OUT_MP4"
fi

echo "Created: $OUT_MP4"

OUT_TXT=""
if [[ -n "$WHISPER_MODEL" ]]; then
  command -v whisper >/dev/null 2>&1 || {
    echo "Error: --whisper requested but 'whisper' CLI not found in PATH." >&2
    exit 1
  }
  echo "[2/3] Generating timestamped transcript with Whisper (${WHISPER_MODEL})..."
  whisper "$OUT_MP4" --model "$WHISPER_MODEL" --output_format txt --output_dir "$DIR"
  OUT_TXT="${DIR}/${STEM}_clean.txt"
else
  echo "[2/3] Skipping Whisper transcription (pass --whisper medium to enable)."
fi

if [[ -n "$RCLONE_DEST" ]]; then
  command -v rclone >/dev/null 2>&1 || {
    echo "Error: --rclone-dest requested but 'rclone' CLI not found in PATH." >&2
    exit 1
  }
  echo "[3/3] Copying outputs to ${RCLONE_DEST} via rclone..."
  rclone copy "$OUT_MP4" "$RCLONE_DEST" --progress
  if [[ -n "$OUT_TXT" && -f "$OUT_TXT" ]]; then
    rclone copy "$OUT_TXT" "$RCLONE_DEST" --progress
  fi
  echo "Upload complete: ${RCLONE_DEST}"
else
  echo "[3/3] Skipping Google Drive upload (pass --rclone-dest 'gdrive:Folder' to enable)."
fi

echo "Done."
