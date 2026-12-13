#!/bin/bash
# =====================================================================
#  haier-tv.command  —  إعداد وتنظيف شاشة هاير (Google TV / Android TV)
#  الإصدار 2 (مستقر): ملف واحد، آمن لو تشغّله أكثر من مرة.
#
#  التشغيل: دبل كليك على الملف (أو: bash haier-tv.command)
#  خيارات اختيارية من الطرفية:
#     bash haier-tv.command            تشغيل كامل (الافتراضي)
#     bash haier-tv.command status     فحص الحالة فقط بدون أي تغيير
#     bash haier-tv.command restore    إرجاع الشاشة مثل ما كانت
#     bash haier-tv.command 192.168.1.66   تحديد عنوان الشاشة يدوياً
# =====================================================================

set -u

BASE="$(cd "$(dirname "$0")" && pwd)/haier-tv"
mkdir -p "$BASE" || { echo "ما قدرت أسوي مجلد العمل"; exit 1; }
cd "$BASE" || exit 1

LOG="$BASE/log-$(date +%Y%m%d-%H%M%S).txt"
exec > >(tee -a "$LOG") 2>&1

ADB="$BASE/platform-tools/adb"
STATE="$BASE/state.txt"          # سطر لكل تغيير: disabled|removed <package>
IPFILE="$BASE/tv-ip.txt"
APK="$BASE/tvos-launcher.apk"
LAUNCHER_PKG="com.techgenius.tvoslauncher"
LAUNCHER_ACT="$LAUNCHER_PKG/.MainActivity"
LOCK="$BASE/.lock"
T=""

# ---------- أدوات مساعدة ----------
say()  { printf '%s\n' "$*"; }
ok()   { printf '   ✔ %s\n' "$*"; }
warn() { printf '   ⚠ %s\n' "$*"; }
die()  { printf '\n✖ %s\n' "$*"; say "السجل محفوظ في: $LOG"; finish 1; }

finish() {
  rm -f "$LOCK"
  # يخلي النافذة مفتوحة إذا انفتح بدبل كليك
  if [ -t 0 ]; then printf '\nاضغط Enter للإغلاق...'; read -r _; fi
  exit "${1:-0}"
}
trap 'rm -f "$LOCK"' EXIT
trap 'say ""; die "توقف التشغيل."' INT TERM

# منع التشغيل مرتين بنفس الوقت
if [ -f "$LOCK" ] && kill -0 "$(cat "$LOCK" 2>/dev/null)" 2>/dev/null; then
  say "الملف شغّال أصلاً في نافذة ثانية. انتظره يخلص."; exit 1
fi
echo $$ > "$LOCK"

# أمر adb مع إعادة محاولة تلقائية إذا انقطع الاتصال
sh_tv() {
  local out n
  for n in 1 2 3; do
    out=$("$ADB" -s "$T" shell "$@" </dev/null 2>&1) && { printf '%s' "$out" | tr -d '\r'; return 0; }
    case "$out" in
      *"not found"*|*offline*|*"no devices"*|*"closed"*|*"failed to connect"*) reconnect >/dev/null 2>&1 ;;
      *) printf '%s' "$out" | tr -d '\r'; return 1 ;;
    esac
  done
  printf '%s' "$out" | tr -d '\r'; return 1
}

# ترحيل سجلات النسخة القديمة (disabled.txt / removed.txt)
migrate_old_state() {
  local p
  [ -f "$BASE/disabled.txt" ] && { while read -r p; do [ -n "$p" ] && state_add disabled "$p"; done < "$BASE/disabled.txt"; mv -f "$BASE/disabled.txt" "$BASE/disabled.txt.old"; }
  [ -f "$BASE/removed.txt" ]  && { while read -r p; do [ -n "$p" ] && state_add removed "$p"; done < "$BASE/removed.txt";  mv -f "$BASE/removed.txt" "$BASE/removed.txt.old"; }
}
state_add() { grep -qx "$1 $2" "$STATE" 2>/dev/null || echo "$1 $2" >> "$STATE"; }
pkg_exists()  { sh_tv pm list packages "$1" | grep -qx "package:$1"; }
pkg_enabled() { ! sh_tv pm list packages -d "$1" | grep -qx "package:$1"; }
pkg_present_for_user() { sh_tv pm list packages --user 0 "$1" | grep -qx "package:$1"; }

# ---------- 1) أداة ADB ----------
ensure_adb() {
  if [ -x "$ADB" ] && "$ADB" version >/dev/null 2>&1; then return; fi
  say "تحميل أداة ADB من جوجل..."
  local z="$BASE/pt.zip"
  curl -fL --retry 3 --connect-timeout 15 -o "$z" \
    https://dl.google.com/android/repository/platform-tools-latest-darwin.zip \
    || die "فشل تحميل ADB. تأكد من الإنترنت."
  unzip -q -o "$z" -d "$BASE" || die "الملف المحمّل تالف، شغّل مرة ثانية."
  rm -f "$z"
  xattr -dr com.apple.quarantine "$BASE/platform-tools" 2>/dev/null
  "$ADB" version >/dev/null 2>&1 || die "ADB ما اشتغل على هذا الماك."
  ok "ADB جاهز"
}

# ---------- 2) إيجاد الشاشة والاتصال ----------
is_ready() { [ "$("$ADB" -s "$1" get-state 2>/dev/null)" = "device" ]; }

try_ip() {
  local cand="$1:5555"
  "$ADB" connect "$cand" >/dev/null 2>&1
  local n; for n in 1 2 3; do is_ready "$cand" && { T="$cand"; return 0; }; sleep 1; done
  # موجود بس ينتظر الموافقة؟
  "$ADB" devices | grep -q "^${cand}[[:space:]]*unauthorized" && { T="$cand"; return 2; }
  return 1
}

scan_network() {
  local my net i tmp
  my=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null)
  [ -z "$my" ] && die "الماك مو متصل بالواي فاي."
  net=${my%.*}; tmp=$(mktemp)
  say "البحث عن الشاشة في الشبكة $net.x ..."
  for i in $(seq 1 254); do
    ( nc -z -G 1 "$net.$i" 5555 >/dev/null 2>&1 && echo "$net.$i" >> "$tmp" ) &
    # لا تفتح أكثر من 64 فحص بنفس اللحظة
    [ $((i % 64)) -eq 0 ] && wait
  done; wait
  cat "$tmp"; rm -f "$tmp"
}

reconnect() {
  [ -n "$T" ] && { "$ADB" connect "$T" >/dev/null 2>&1; is_ready "$T"; }
}

connect_tv() {
  "$ADB" start-server >/dev/null 2>&1
  local ip cands r n
  if [ -n "${1:-}" ]; then cands="$1"
  elif [ -s "$IPFILE" ]; then cands="$(cat "$IPFILE")"
  else cands=""; fi

  for ip in $cands; do try_ip "$ip"; r=$?; [ $r -ne 1 ] && break; done
  if [ -z "$T" ]; then
    cands=$(scan_network)
    [ -z "$cands" ] && die "ما لقيت الشاشة. تأكد إن (تصحيح الأخطاء عبر الشبكة) مفعّل والشاشة على نفس الواي فاي."
    for ip in $cands; do
      try_ip "$ip"; r=$?
      [ $r -ne 1 ] && break
    done
  fi
  [ -z "$T" ] && die "لقيت أجهزة بس ما قدرت أتصل بأي واحد."

  if ! is_ready "$T"; then
    say ">> على الشاشة: وافق على رسالة (السماح بالتصحيح؟) واختر (سماح دائماً)"
    for n in $(seq 1 60); do "$ADB" connect "$T" >/dev/null 2>&1; is_ready "$T" && break; sleep 2; done
    is_ready "$T" || die "ما تمت الموافقة على الشاشة خلال دقيقتين."
  fi
  echo "${T%:*}" > "$IPFILE"
  ok "متصل بـ $(sh_tv getprop ro.product.model) — أندرويد $(sh_tv getprop ro.build.version.release) — ${T%:*}"
}

wait_for_boot() {
  say "انتظار الشاشة تشتغل بعد إعادة التشغيل..."
  sleep 15
  local n
  for n in $(seq 1 45); do
    "$ADB" connect "$T" >/dev/null 2>&1
    [ "$("$ADB" -s "$T" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && { ok "الشاشة اشتغلت"; return 0; }
    sleep 4
  done
  warn "الشاشة تأخرت ترجع. شغّل الملف (status) بعدين للتأكد."
  return 1
}

# ---------- 3) الواجهة tvOS Launcher ----------
install_launcher() {
  say "1) واجهة tvOS Launcher"
  local url tmp="$BASE/tvos-new.apk"
  url=$(curl -fsS --connect-timeout 15 https://api.github.com/repos/techgenius1/tvOS-Launcher/releases/latest 2>/dev/null \
        | grep -o '"browser_download_url": *"[^"]*\.apk"' | head -1 | sed 's/.*"\(http[^"]*\)"/\1/')
  if [ -n "$url" ] && curl -fL --retry 3 --connect-timeout 15 -s -o "$tmp" "$url" && unzip -tq "$tmp" >/dev/null 2>&1; then
    mv -f "$tmp" "$APK"; ok "آخر إصدار: ${url##*/}"
  else
    rm -f "$tmp"
    [ -s "$APK" ] && warn "ما قدرت أحمّل من GitHub، باستخدم النسخة المحفوظة" || die "ما قدرت أحمّل الواجهة ولا فيه نسخة محفوظة."
  fi

  local out; out=$("$ADB" -s "$T" install -r "$APK" 2>&1 | tr -d '\r')
  case "$out" in
    *Success*) ok "تركّبت" ;;
    *INSTALL_FAILED_UPDATE_INCOMPATIBLE*)
      warn "النسخة الموجودة بتوقيع مختلف، باحذفها وأركّب من جديد"
      "$ADB" -s "$T" uninstall "$LAUNCHER_PKG" >/dev/null 2>&1
      "$ADB" -s "$T" install "$APK" 2>&1 | grep -q Success && ok "تركّبت" || die "فشل التركيب: $out" ;;
    *) pkg_exists "$LAUNCHER_PKG" && warn "التحديث فشل بس الواجهة موجودة: $out" || die "فشل التركيب: $out" ;;
  esac

  sh_tv cmd package set-home-activity "$LAUNCHER_ACT" >/dev/null 2>&1 \
    || sh_tv pm set-home-activity "$LAUNCHER_ACT" >/dev/null 2>&1
  sh_tv cmd notification allow_listener "$LAUNCHER_PKG/$LAUNCHER_PKG.MediaWatchService" >/dev/null 2>&1
  check_home && ok "صارت الواجهة الأساسية" || warn "ما تأكدت إنها الأساسية — اضغط زر الهوم واختر tvOS Launcher ثم (دائماً)"
}

check_home() {
  sh_tv cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME \
    | grep -q "$LAUNCHER_PKG"
}

# ---------- 4) التنظيف ----------
# تعطيل (ينرجع بسهولة)
DISABLE_LIST="
com.google.android.apps.tv.launcherx
com.google.android.tvlauncher
com.google.android.leanbacklauncher
com.google.android.tvrecommendations
com.google.android.leanbacklauncher.recommendations
com.google.android.apps.tv.dreamx
com.google.android.backdrop
com.google.android.tvtutorials
com.google.android.feedback
com.google.android.marvin.talkback
com.google.android.play.games
com.android.printspooler
"
# حذف للمستخدم (ينرجع بأمر install-existing)
REMOVE_LIST="
com.haier.launcher.haiermatrix
com.haier.gamingbar
com.haier.tvhousekeeper
com.haier.smarthome
com.haier.tv.hmagicboard
ru.haier.evo
com.haier.apps.evoSmart
com.haierubic.usmartdevice
com.haier.apps
tv.anoki.acr.anokiacroptin
com.cltv.fast
fusion.android.tv.demo
com.google.android.videos
com.benq.screenshareios
com.apgsolutionsllc.APGSOLUTIONSLLC0007
"
# ممنوع لمسها أبداً (الصورة، المداخل، القنوات، الكاست، البحث)
PROTECT_RE='^(com\.mediatek\.|com\.cvte\.|mediatek\.|com\.at\.factory\.|com\.mstar\.|com\.google\.android\.(gms|gsf|katniss|apps\.mediashell|tv\.assistant|inputmethod)|com\.android\.)'

clean_tv() {
  # أمان: لا تحذف الواجهة الأصلية إذا الجديدة مو شغّالة
  local launcher_ok=1
  check_home || launcher_ok=0

  say "2) تعطيل الخدمات الثقيلة"
  local p r c=0
  for p in $DISABLE_LIST; do
    printf '%s' "$p" | grep -Eq "$PROTECT_RE" && continue
    pkg_exists "$p" || continue
    case "$p" in *launcher*) [ $launcher_ok -eq 0 ] && { warn "خليت $p لأن الواجهة الجديدة مو مؤكدة"; continue; } ;; esac
    if pkg_enabled "$p"; then
      r=$(sh_tv pm disable-user --user 0 "$p")
      case "$r" in *disabled-user*|*"new state: disabled"*) state_add disabled "$p"; ok "عُطّل: $p"; c=$((c+1)) ;;
                   *) warn "ما تعطّل (محمي من النظام): $p" ;; esac
    fi
  done
  [ $c -eq 0 ] && ok "كل شيء معطّل من قبل"

  say "3) حذف تطبيقات هاير والإعلانات"
  c=0
  for p in $REMOVE_LIST; do
    printf '%s' "$p" | grep -Eq "$PROTECT_RE" && continue
    pkg_present_for_user "$p" || continue
    case "$p" in *launcher*) [ $launcher_ok -eq 0 ] && { warn "خليت $p لأن الواجهة الجديدة مو مؤكدة"; continue; } ;; esac
    r=$(sh_tv pm uninstall -k --user 0 "$p")
    case "$r" in Success*) state_add removed "$p"; ok "حُذف: $p"; c=$((c+1)) ;;
                 *) warn "ما انحذف: $p ($r)" ;; esac
  done
  [ $c -eq 0 ] && ok "كل شيء محذوف من قبل"

  say "4) تسريع"
  local k; for k in window_animation_scale transition_animation_scale animator_duration_scale; do
    sh_tv settings put global "$k" 0.5 >/dev/null
  done; ok "الحركات 0.5"
  sh_tv pm trim-caches 999G >/dev/null 2>&1 && ok "الكاش انمسح"
  say "   تحسين التطبيقات (دقيقة أو دقيقتين)..."
  "$ADB" -s "$T" shell cmd package bg-dexopt-job >/dev/null 2>&1 && ok "التطبيقات تحسّنت" || warn "التحسين ما اكتمل، مو مشكلة"
}

# ---------- 5) ملف الاسترجاع ----------
write_restore() {
  local R; R="$(dirname "$BASE")/haier-tv-restore.command"
  cat > "$R" <<EOF
#!/bin/bash
# يرجّع الشاشة مثل ما كانت (يتولد تلقائياً — لا تعدّله)
exec bash "\$(cd "\$(dirname "\$0")" && pwd)/haier-tv.command" restore
EOF
  chmod +x "$R"
}

do_restore() {
  say "إرجاع الشاشة مثل ما كانت..."
  [ -s "$STATE" ] || warn "ما فيه سجل تغييرات، باسترجع القائمة المعروفة كاملة"
  local list p
  list=$( [ -s "$STATE" ] && cat "$STATE" || { for p in $REMOVE_LIST; do echo "removed $p"; done; for p in $DISABLE_LIST; do echo "disabled $p"; done; } )
  printf '%s\n' "$list" | while read -r kind p; do
    [ -z "$p" ] && continue
    case "$kind" in
      removed)  sh_tv cmd package install-existing "$p" >/dev/null 2>&1 && ok "رجع: $p" ;;
      disabled) sh_tv pm enable "$p" >/dev/null 2>&1 && ok "تفعّل: $p" ;;
    esac
  done
  for p in com.google.android.apps.tv.launcherx com.google.android.tvlauncher com.haier.launcher.haiermatrix; do
    pkg_exists "$p" && { sh_tv pm enable "$p" >/dev/null 2>&1; sh_tv cmd package install-existing "$p" >/dev/null 2>&1; }
  done
  "$ADB" -s "$T" uninstall "$LAUNCHER_PKG" </dev/null >/dev/null 2>&1 && ok "انحذفت tvOS Launcher"
  for k in window_animation_scale transition_animation_scale animator_duration_scale; do sh_tv settings put global "$k" 1 >/dev/null; done
  mv -f "$STATE" "$STATE.restored-$(date +%s)" 2>/dev/null
  ok "تم الاسترجاع"
}

# ---------- 6) تقرير الحالة ----------
status() {
  say ""; say "===== حالة الشاشة ====="
  check_home && ok "الواجهة: tvOS Launcher" || warn "الواجهة: مو tvOS Launcher"
  local mem; mem=$(sh_tv cat /proc/meminfo | awk '/MemTotal/{t=$2}/MemAvailable/{a=$2}END{printf "%d MB متاح من %d MB",a/1024,t/1024}')
  ok "الذاكرة: $mem"
  ok "التخزين: $(sh_tv df -h /data | tail -1 | awk '{print $4" فاضي من "$2}')"
  ok "الحركات: $(sh_tv settings get global animator_duration_scale)"
  [ -s "$STATE" ] && ok "تغييرات مسجّلة: $(grep -c ^disabled "$STATE") معطّل، $(grep -c ^removed "$STATE") محذوف"
}

# =================== التشغيل ===================
MODE="full"; IPARG=""
case "${1:-}" in
  status|restore) MODE="$1"; IPARG="${2:-}" ;;
  [0-9]*.[0-9]*.[0-9]*.[0-9]*) IPARG="$1" ;;
esac

say "=== شاشة هاير — $(date '+%Y-%m-%d %H:%M') — وضع: $MODE ==="
migrate_old_state
ensure_adb
connect_tv "$IPARG"

case "$MODE" in
  status)  status ;;
  restore) do_restore; "$ADB" -s "$T" reboot; say "الشاشة تعيد التشغيل." ;;
  full)
    install_launcher
    clean_tv
    write_restore
    status
    say ""; say "إعادة تشغيل الشاشة..."
    "$ADB" -s "$T" reboot
    wait_for_boot && { check_home && ok "الواجهة شغّالة بعد إعادة التشغيل" || warn "بعد التشغيل: اضغط زر الهوم واختر tvOS Launcher"; }
    ;;
esac

say ""; say "=== انتهى ✔  (السجل: ${LOG##*/}) ==="
finish 0
