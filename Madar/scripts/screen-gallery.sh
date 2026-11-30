#!/bin/bash
# Screen-state gallery (development only; nothing of this ships in the app).
# Launches the Debug app on the approved iPhone simulator once per curated fixture state and saves one screenshot each,
# then builds an HTML contact sheet so every room can be reviewed in one page.
# Usage: bash scripts/screen-gallery.sh [--only <room>] [--dark] [--list]
#   --only <room>  lobby|habits|quran|diary|money|mihbara     --dark  also capture dark mode     --list  print the manifest, do nothing else
# SKIP_BUILD=1 reuses the last Debug build; GALLERY_SETTLE (default 6 s) waits for each room's data before the shot. Output: Artifacts/gallery/<stamp>/<room>-<state>-<light|dark>.png and index.html
# Only fixtures that exist in App/*Fixture.swift are listed; one failing state is logged and the loop goes on (exit 1 at the end).
set -uo pipefail
cd "$(dirname "$0")/.."

# room|state|start tab|ENV=VALUE (space separated, may be empty)|Arabic label
MANIFEST=(
  "lobby|habits-showcase|foundation|MADAR_UI_HABIT_FIXTURE=showcase|الواجهة مع عادات متنوعة"
  "lobby|habits-six|foundation|MADAR_UI_HABIT_FIXTURE=lobbySix|الواجهة بست عادات"
  "lobby|money-showcase|foundation|MADAR_UI_MONEY_FIXTURE=showcase|الواجهة مع المال"
  "habits|showcase|habits|MADAR_UI_HABIT_FIXTURE=showcase|العادات: عرض كامل"
  "habits|at-risk|habits|MADAR_UI_HABIT_FIXTURE=atRisk|العادات: سلسلة مهددة"
  "habits|history|habits|MADAR_UI_HABIT_FIXTURE=history|العادات: سجل طويل"
  "habits|since-overdue|habits|MADAR_UI_HABIT_FIXTURE=sinceOverdue|العادات: منذ ... متأخرة"
  "quran|home|quran|MADAR_UI_QURAN_FIXTURE=home|القرآن: الرئيسية"
  "quran|missed-day|quran|MADAR_UI_QURAN_FIXTURE=missedDay|القرآن: يوم فائت"
  "quran|day-close|quran|MADAR_UI_QURAN_FIXTURE=dayClose|القرآن: إغلاق اليوم"
  "quran|khatma-start|quran|MADAR_UI_QURAN_FIXTURE=khatmaStart|القرآن: بداية ختمة"
  "diary|home|notes|MADAR_UI_DIARY_FIXTURE=home|اليوميات: الرئيسية"
  "diary|empty|notes|MADAR_UI_DIARY_FIXTURE=empty|اليوميات: فارغة"
  "diary|welcome|notes|MADAR_UI_DIARY_FIXTURE=welcome|اليوميات: الترحيب"
  "diary|echoes|notes|MADAR_UI_DIARY_FIXTURE=echoes|اليوميات: أصداء"
  "money|showcase|money|MADAR_UI_MONEY_FIXTURE=showcase|المال: عرض كامل"
  "money|empty|money|MADAR_UI_MONEY_FIXTURE=empty|المال: فارغ"
  "money|hidden|money|MADAR_UI_MONEY_FIXTURE=hidden|المال: مبالغ مخفية"
  "money|budget|money|MADAR_UI_MONEY_FIXTURE=budget|المال: الميزانية"
  "money|analysis|money|MADAR_UI_MONEY_FIXTURE=analysis|المال: التحليل"
  "money|subscriptions|money|MADAR_UI_MONEY_FIXTURE=subscriptions|المال: الاشتراكات"
  "money|messages|money|MADAR_UI_MONEY_FIXTURE=messages|المال: الرسائل"
  "mihbara|home|mihbara|MADAR_UI_MIHBARA_FIXTURE=home|المحبرة: المكتبة"
  "mihbara|empty|mihbara|MADAR_UI_MIHBARA_FIXTURE=empty|المحبرة: فارغة"
  "mihbara|reader|mihbara|MADAR_UI_MIHBARA_FIXTURE=reader|المحبرة: القارئ"
  "mihbara|missing-file|mihbara|MADAR_UI_MIHBARA_FIXTURE=missingFile|المحبرة: ملف مفقود"
)

ONLY=""; DARK=0; LIST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --only) ONLY="${2:-}"; [ -n "$ONLY" ] || { echo "screen-gallery: --only needs a room" >&2; exit 2; }; shift 2 ;;
    --dark) DARK=1; shift ;;
    --list) LIST=1; shift ;;
    *) echo "screen-gallery: unknown flag $1 (use --only <room>, --dark, --list)" >&2; exit 2 ;;
  esac
done

if [ "$LIST" = 1 ]; then
  for row in "${MANIFEST[@]}"; do
    IFS='|' read -r room state tab env label <<< "$row"
    [ -z "$ONLY" ] || [ "$ONLY" = "$room" ] || continue
    printf '%-8s %-16s tab=%-10s %s  # %s\n' "$room" "$state" "$tab" "$env" "$label"
  done
  exit 0
fi

STAMP=$(date +%Y%m%d-%H%M%S)
OUT="Artifacts/gallery/$STAMP"; mkdir -p "$OUT"
THEMES=(light); [ "$DARK" = 1 ] && THEMES=(light dark)
failed=0; shot=0; first=1
: > "$OUT/manifest.tsv"
for row in "${MANIFEST[@]}"; do
  IFS='|' read -r room state tab env label <<< "$row"
  [ -z "$ONLY" ] || [ "$ONLY" = "$room" ] || continue
  for theme in "${THEMES[@]}"; do
    name="$room-$state-$theme"
    if [ "$first" = 1 ] && [ "${SKIP_BUILD:-0}" != "1" ]; then skip=0; else skip=1; fi
    log=$(SKIP_BUILD=$skip SMOKE_SETTLE=${GALLERY_SETTLE:-6} bash scripts/verify-smoke.sh "MADAR_UI_START_TAB=$tab" "MADAR_UI_THEME=$theme" "MADAR_UI_NOW=${GALLERY_NOW:-2026-10-15T15:00:00+03:00}" $env 2>&1); rc=$?
    path=$(printf '%s\n' "$log" | sed -n 's/.*Screenshot: //p' | tail -1)
    if [ $rc -eq 0 ] && [ -s "$path" ]; then
      cp "$path" "$OUT/$name.png"; shot=$((shot+1))
      printf '%s\t%s\t%s\t%s\t%s\n' "$room" "$state" "$theme" "$label" "$name.png" >> "$OUT/manifest.tsv"
      echo "ok    $name"
    else
      failed=$((failed+1)); echo "FAIL  $name: $(printf '%s\n' "$log" | tail -1)" >&2
      # A failed first run may have been the build; do not skip the build for the next state.
      if [ "$first" = 1 ] && [ "$skip" = 0 ] && printf '%s' "$log" | grep -q "BUILD FAILED"; then echo "screen-gallery: build failed, stopping" >&2; exit 1; fi
    fi
    first=0
  done
done
python3 scripts/screen-gallery-index.py "$OUT" || true
echo "screen-gallery: $shot captured, $failed failed. Open $OUT/index.html"
[ $failed -eq 0 ]
