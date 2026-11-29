#!/bin/bash
# ru-helium: a Helium profile "ru" on macOS for Russian websites.
#
# Adds a profile "ru" (red) to Helium and makes only that profile trust the
# Russian Trusted Root CA (Ministry of Digital Development), and only for names
# under .ru, .рф and .su, plus a few Russian banks' .com sites (DOMAINS
# below). Other Helium profiles, the macOS Keychain and other
# apps are not changed. If Helium is missing, offers to install it: with
# Homebrew if present, otherwise from Helium's official GitHub releases.
#
# How: Helium (Chromium) keeps certificates imported by the user in a small
# database inside each profile ("ServerCertificate"), each with a trust setting
# and optional allowed names, as set in helium://certificate-manager. The
# script writes that entry directly while Helium is closed. Only standard macOS
# tools are used (bash, curl, openssl, sqlite3, osascript).
#
# Usage: install.sh [--profile="Name"]
#   A re-run updates the ru profile, and the allowed sites in every other
#   profile that already has the certificate (e.g. a renamed ru); it asks
#   before making a new ru profile next to a renamed one.
#   --profile="Name" only adds or updates the certificate in the existing
#   profile with that name in Helium's profile menu (nothing else changes).
# Environment overrides: RU_HELIUM_LANG=ru|en, RU_HELIUM_YES=1 (answer yes to
# all questions), HELIUM_APP=/path/to/Helium.app, HELIUM_USER_DATA_DIR=dir
# (testing: only Helium instances using that folder are touched).
# Source and documentation: https://github.com/e-kotov/ru-helium

main() {
  set -euo pipefail

  local CA_URL=https://gu-st.ru/content/lending/russian_trusted_root_ca_pem.crt
  local CA_SHA256=d26d2d0231b7c39f92cc738512ba54103519e4405d68b5bd703e9788ca8ecf31
  local NAME=ru DIR=ru MARKER=.ru-helium
  # Names under which the certificate is accepted (.рф is written xn--p1ai).
  # A leading dot means "any name under this zone"; a name without one means
  # that site and its subdomains. The .com sites are Russian banks and the
  # Moscow Exchange whose own certificates come from this root (checked from a
  # Russian address, 29 November 2026); other .com sites stay excluded.
  local DOMAINS=".ru .xn--p1ai .su sberbank.com sberbank-cib.com vtb.com alfabank.com alfa-bank.com bspb.com moex.com"
  # Profile colour (opaque red, as a signed 32-bit ARGB number) and Chromium's
  # "tonal spot" colour variant.
  local COLOR=-2937041 VARIANT=1
  APP=""; TMP=""; WAS_RUNNING=0; HEADLESS_PID=""; TEST_MODE=0
  JOURNAL=0; MARK=""; UD=""; NEW_PROFILE=0; MOUNT=""

  LANG_UI=${RU_HELIUM_LANG:-}
  if [ -z "$LANG_UI" ]; then
    case $(defaults read -g AppleLanguages 2>/dev/null | sed -n 2p | tr -d ' ",') in
      ru*) LANG_UI=ru ;; *) LANG_UI=en ;;
    esac
  fi
  TARGET=""
  local a
  for a in ${1+"$@"}; do
    case $a in
      --profile=?*) TARGET=${a#--profile=} ;;
      *) say "Неизвестный параметр: $a (можно только --profile=\"Имя профиля\")." \
             "Unknown option: $a (only --profile=\"Profile name\" is allowed)." >&2; exit 2 ;;
    esac
  done
  trap on_exit EXIT
  trap 'exit 130' INT TERM HUP

  [ "$(uname)" = Darwin ] || die "Этот скрипт только для macOS." "This script is for macOS only."
  TMP=$(mktemp -d)
  write_json_tool

  # Helium's data folder. It is always passed explicitly: in headless mode
  # Chromium would otherwise use a temporary folder.
  UD=${HELIUM_USER_DATA_DIR:-$HOME/Library/Application Support/net.imput.helium}
  UD=${UD%/}
  [ -z "${HELIUM_USER_DATA_DIR:-}" ] || TEST_MODE=1
  if [ -e "$UD" ] && ! ls "$UD" >/dev/null 2>&1; then
    die "macOS не даёт Терминалу доступ к данным Helium. Разрешите доступ (Системные настройки → Конфиденциальность и безопасность) и запустите команду снова." \
        "macOS does not let Terminal read Helium's data. Allow access (System Settings → Privacy & Security) and run the command again."
  fi

  # Only one run per Helium data folder: the script runs itself again under
  # lockf(1), which holds a lock for exactly as long as that run lives.
  if [ "${RU_HELIUM_LOCKED:-}" != "$UD" ] && [ -f "$0" ]; then
    local lf; lf="${TMPDIR:-/tmp}/ru-helium-$(md5 -q -s "$UD").lock"
    set +e
    RU_HELIUM_LOCKED="$UD" lockf -t 0 "$lf" /bin/bash "$0" "$@"
    local rc=$?
    set -e
    trap - EXIT INT TERM HUP; rm -rf "$TMP"
    [ "$rc" -ne 75 ] || die "Скрипт уже запущен в другом окне." "The script is already running in another window."
    exit "$rc"
  fi

  # --- Helium ----------------------------------------------------------------
  APP=$(find_helium)
  if [ -n "${HELIUM_APP:-}" ] && [ "$APP" != "${HELIUM_APP%/}" ]; then
    die "Helium не найден: $HELIUM_APP" "Helium not found: $HELIUM_APP"
  fi
  if [ -z "$APP" ]; then
    local brew=""
    brew=$(command -v brew || true)
    for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
      [ -n "$brew" ] || { [ -x "$b" ] && brew=$b; } || true
    done
    if [ -n "$brew" ]; then
      ask "Helium не установлен. Установить его через Homebrew? [Y/n] " \
          "Helium is not installed. Install it with Homebrew? [Y/n] " y || manual_helium
      say "Устанавливаю Helium через Homebrew…" "Installing Helium with Homebrew…"
      # Apple Silicon Homebrew refuses to run under Rosetta (e.g. a Terminal
      # opened with "Open using Rosetta"): run it natively.
      local native=""
      case $brew in
        /opt/homebrew/*) [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" != 1 ] || native="arch -arm64" ;;
      esac
      if $native "$brew" list --cask helium-browser >/dev/null 2>&1; then
        $native "$brew" reinstall --cask helium-browser || manual_helium
      else
        $native "$brew" install --cask helium-browser || manual_helium
      fi
      APP=$(find_helium)
    else
      ask "Helium не установлен. Скачать и установить его с официальной страницы Helium на GitHub? [Y/n] " \
          "Helium is not installed. Download and install it from Helium's official GitHub page? [Y/n] " y || manual_helium
      local dest=/Applications
      [ -w "$dest" ] || dest="$HOME/Applications"
      say "Загружаю Helium (около 120 МБ)…" "Downloading Helium (about 120 MB)…"
      install_helium_dmg "$dest" || manual_helium
      APP="$dest/Helium.app"
    fi
    [ -n "$APP" ] || die "Helium установлен, но не найден." "Helium was installed but cannot be found."
  fi
  BIN="$APP/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")"

  # --- certificate (before anything is closed or changed) ---------------------
  say "1/3 Загружаю и проверяю сертификат Минцифры…" "1/3 Downloading and verifying the Ministry certificate…"
  curl -fsSL --connect-timeout 15 --max-time 60 "$CA_URL" -o "$TMP/ca.pem" ||
    die "Не удалось загрузить сертификат с gu-st.ru. Проверьте подключение к интернету." \
        "Could not download the certificate from gu-st.ru. Check the internet connection."
  openssl x509 -in "$TMP/ca.pem" -outform der -out "$TMP/ca.der"
  local hash; hash=$(openssl dgst -sha256 "$TMP/ca.der" | awk '{print $NF}')
  [ "$hash" = "$CA_SHA256" ] ||
    die "Отпечаток сертификата не совпадает ($hash)." "Certificate fingerprint does not match ($hash)."
  HASH=$hash
  # Trust settings, as Helium stores them (protobuf CertificateMetadata):
  # trust { trust_type: TRUSTED } constraints { dns_names: DOMAINS, cidrs }.
  local c="" d
  for d in $DOMAINS; do c="${c}0a$(varint ${#d})$(printf '%s' "$d" | xxd -p | tr -d '\n')"; done
  # IP addresses: only 192.0.2.0/32 (a reserved documentation address that is
  # never used on the internet), so the root cannot vouch for a certificate
  # issued to any real IP address, IPv4 or IPv6.
  c="${c}1a080a04c00002001020"
  META="0a02080312$(varint $(( ${#c} / 2 )))$c"
  DER=$(xxd -p "$TMP/ca.der" | tr -d '\n')

  # --profile="Name": add or update the certificate in that existing profile
  # only (any profile, as named in Helium's profile menu); its name, colour and
  # other settings are not changed.
  if [ -n "$TARGET" ]; then
    local tdir; tdir=$(profile_by_name "$TARGET")
    update_profiles "$tdir"
    exit 0
  fi


  # The profile folder: the script's own folder whose profile Helium still lists
  # as "ru" (a re-run updates it). A profile the user has renamed is left as
  # it is, and a new "ru" profile is made in the next free folder (ru-2,
  # ru-3, ...). Folders the script did not make are never used.
  pick_dir() {
    local i=1 c n
    while [ "$i" -le 50 ]; do
      c=ru; [ "$i" = 1 ] || c="ru-$i"
      if [ ! -e "$UD/$c" ] && [ ! -L "$UD/$c" ]; then DIR=$c; return 0; fi
      if [ -d "$UD/$c" ] && [ ! -L "$UD/$c" ]; then
        if [ -f "$UD/$c/$MARKER" ]; then
          n=""
          [ ! -f "$UD/Local State" ] || n=$(json get "$UD/Local State" "profile.info_cache.$c.name")
          # Not listed yet (an earlier run stopped early) or still "ru".
          if [ -z "$n" ] || [ "$n" = "$NAME" ]; then DIR=$c; return 0; fi
        elif [ -z "$(ls -A "$UD/$c")" ]; then
          DIR=$c; return 0          # empty, left by an interrupted run
        fi
      fi
      i=$((i + 1))
    done
    die "Не найдена свободная папка для профиля." "No free folder for the profile."
  }
  pick_dir

  # Refuse a "ru" profile or folder this script did not create, and anything
  # that is a link rather than a real file or folder (read-only check).
  check_foreign() {
    local f
    for f in "$UD/Local State" "$UD/$DIR" "$UD/$DIR/$MARKER" "$UD/$DIR/ServerCertificate" "$UD/$DIR/Preferences"; do
      [ ! -L "$f" ] || die "«${f}» — ссылка, а не файл; ничего не изменено." "\"$f\" is a link, not a file; nothing was changed."
    done
    # (An empty folder, as left by a run interrupted right after creating it,
    # is taken over.)
    if [ -e "$UD/$DIR" ] && { [ ! -d "$UD/$DIR" ] ||
       { [ ! -f "$UD/$DIR/$MARKER" ] && [ -n "$(ls -A "$UD/$DIR")" ]; }; }; then
      die "Папка профиля «${DIR}» уже есть и создана не этим скриптом; ничего не изменено." \
          "A profile folder \"${DIR}\" exists and was not created by this script; nothing was changed."
    fi
    if [ -f "$UD/Local State" ] &&
       json list "$UD/Local State" | awk -F '\t' -v n="$NAME" -v d="$DIR" '$2 == n && $1 != d { f = 1 } END { exit !f }'; then
      die "В Helium уже есть профиль «${NAME}», созданный не этим скриптом; ничего не изменено. Переименуйте его и запустите команду снова." \
          "Helium already has a \"${NAME}\" profile not created by this script; nothing was changed. Rename it and run the command again."
    fi
  }
  check_foreign

  # --- close Helium ----------------------------------------------------------
  # Profiles can only be changed while Helium is closed.
  if [ -n "$(helium_pids)" ]; then
    ask "Helium нужно закрыть на несколько секунд. Открытые вкладки вернутся, только если в настройках при запуске выбрано «Ранее открытые вкладки». Закрыть сейчас? [Y/n] " \
        "Helium must close for a few seconds. Open tabs come back only if \"Continue where you left off\" is chosen in Settings. Close it now? [Y/n] " y ||
      die "Закройте Helium и запустите команду снова." "Quit Helium and run the command again."
    WAS_RUNNING=1
    quit_helium ||
      die "Helium не закрылся. Возможно, он показывает окно с вопросом — закройте Helium вручную и запустите команду снова." \
          "Helium did not quit. It may be showing a question — quit Helium yourself and run the command again."
  fi
  ensure_closed
  pick_dir        # again, now that Helium has saved any renaming
  check_foreign   # again, now that Helium has written its final state

  # Profiles that already trust the certificate under another name (e.g. a
  # renamed "ru"; read only now, as Helium keeps the store locked while it
  # runs): their allowed sites are updated too. If the script would now make
  # a new "ru" profile, it asks first; the default is to update only.
  local others; others=$(cert_profiles "$DIR")
  if [ -n "$others" ] && [ ! -f "$UD/$DIR/$MARKER" ]; then
    say "Сертификат Минцифры уже есть в этих профилях, они будут обновлены: $(names_of "$others")." \
        "These profiles already have the Ministry certificate and will be updated: $(names_of "$others")."
    if ! ask "Создать ещё и новый профиль «${NAME}»? [y/N] " "Also create a new \"${NAME}\" profile? [y/N] " n; then
      update_profiles "$(printf '%s\n' "$others" | cut -f1)"
      exit 0
    fi
  fi


  # --- profile ---------------------------------------------------------------
  say "2/3 Создаю профиль «${NAME}» (не открывайте Helium, пока скрипт работает)…" \
      "2/3 Creating the \"${NAME}\" profile (do not open Helium while the script runs)…"
  mkdir -p "$UD"
  if [ ! -e "$UD/$DIR" ]; then
    mkdir "$UD/$DIR"          # fails if something appeared meanwhile
    chmod 700 "$UD/$DIR"
  fi
  [ -f "$UD/$DIR/$MARKER" ] || : > "$UD/$DIR/$MARKER"
  MARK="$UD/$DIR/$MARKER"
  # Journal: what Helium opened at startup before this run, so a failed or
  # interrupted run can put it back (and a retry still knows the original).
  # A journal left by an earlier failed run is used only if Helium still
  # opens "ru" (the failure state); otherwise the user has chosen since.
  if journal_ok && [ -f "$UD/Local State" ] &&
     [ "$(json get "$UD/Local State" profile.last_used)" != "$DIR" ]; then
    : > "$MARK"
  fi
  if ! grep -q '^last=' "$MARK"; then
    local last="" active="" picker=unset
    if [ -f "$UD/Local State" ]; then
      last=$(json get "$UD/Local State" profile.last_used)
      active=$(json get-json "$UD/Local State" profile.last_active_profiles)
      picker=$(json get-json "$UD/Local State" profile.show_picker_on_startup)
      local count; count=$(json list "$UD/Local State" | grep -cv "^$DIR	" || true)
      # Helium shows a picker by default once there are several profiles;
      # if "ru" is the first extra profile, keep it opening straight in.
      if [ -z "$picker" ] && [ "$count" -le 1 ]; then picker=false; fi
    else
      picker=false
    fi
    [ -n "$last" ] || last=Default
    case $active in ''|'[]'|null) active="[\"$last\"]" ;; esac
    printf 'last=%s\nactive=%s\npicker=%s\n' "$last" "$active" "${picker:-unset}" > "$MARK.tmp"
    mv -f "$MARK.tmp" "$MARK"
  fi
  journal_ok || die "Внутренняя ошибка (журнал)." "Internal error (journal)."
  JOURNAL=1

  if [ ! -f "$UD/$DIR/ServerCertificate" ] || [ ! -f "$UD/$DIR/Preferences" ] ||
     ! json list "$UD/Local State" 2>/dev/null | cut -f1 | grep -qx "$DIR"; then
    # Let Helium create the profile itself, without opening a window.
    NEW_PROFILE=1
    run_headless || die "Helium не создал профиль." "Helium did not create the profile."
    [ -f "$UD/$DIR/ServerCertificate" ] && [ -f "$UD/$DIR/Preferences" ] ||
      die "Helium не создал профиль." "Helium did not create the profile."
    check_foreign
  fi

  say "3/3 Добавляю сертификат (только для .ru, .рф, .su и нескольких сайтов банков на .com) и красный цвет…" \
      "3/3 Adding the certificate (for .ru, .рф, .su and a few banks' .com sites only) and the red colour…"
  ensure_closed
  check_foreign
  write_cert "$DIR" "$NAME"
  # Other profiles that already trust the certificate (e.g. a renamed "ru"):
  # bring their allowed sites up to date too.
  others=$(cert_profiles "$DIR")
  local o
  while IFS= read -r o; do [ -z "$o" ] || write_cert "${o%%	*}" "${o#*	}"; done <<EOF
$others
EOF

  # Name and colour (selecting Chromium's own-colour theme; without it Helium
  # falls back to its grey default). For a profile created in this run, one
  # more headless start lets Helium apply the colour to the profile menu. A
  # profile that was used before is never started here (its open tabs stay as
  # they are); Helium applies the colour when it is next opened.
  json set-profile "$UD/$DIR/Preferences" "$NAME" "$COLOR" "$VARIANT" >/dev/null
  if [ "$NEW_PROFILE" = 1 ]; then
    run_headless || die "Helium не применил цвет." "Helium did not apply the colour."
  fi
  ensure_closed
  json set-name "$UD/Local State" "$DIR" "$NAME" >/dev/null
  restore_startup || die "Не удалось вернуть настройки запуска Helium." "Could not restore Helium's startup settings."
  # Helium must not have started while these files were written: a Helium that
  # read the old files would write them back when it quits. (A Helium started
  # after this check reads the new ones.)
  if [ -n "$(helium_pids)" ] || lock_alive; then
    WAS_RUNNING=0
    die "Helium открыли, пока скрипт работал, и он может отменить изменения. Закройте Helium и запустите команду снова." \
        "Helium was opened while the script was running and may undo the changes. Quit Helium and run the command again."
  fi
  if [ "$WAS_RUNNING" = 1 ] && [ "$TEST_MODE" = 0 ]; then
    open -a "$APP" || true
  fi
  WAS_RUNNING=0

  case $(json get "$UD/Local State" "profile.info_cache.$DIR.profile_highlight_color") in
    ''|-1) say "Красный цвет в меню профилей появится после первого открытия профиля «${NAME}»." \
               "The red colour appears in the profile menu after the \"${NAME}\" profile is first opened." ;;
  esac
  say "Готово. Профиль «${NAME}» (красный) — в меню профилей Helium. Сертификат Минцифры добавлен только в него и действует только для сайтов .ru, .рф и .su и нескольких сайтов российских банков на .com (список — в README)." \
      "Done. The red \"${NAME}\" profile is in Helium's profile menu. The Ministry certificate was added to it only, and only for .ru, .рф and .su websites and a few Russian banks' .com sites (list in the README)."
  [ -z "$others" ] || say "Также обновлены профили с сертификатом Минцифры: $(names_of "$others")." \
                          "Also updated, as they have the Ministry certificate: $(names_of "$others")."
}

say() { if [ "$LANG_UI" = ru ]; then printf '%s\n' "$1"; else printf '%s\n' "$2"; fi; }
die() { say "Ошибка: $1" "Error: $2" >&2; exit 1; }

# Protobuf varint of $1, as hex.
varint() {
  local n=$1 out=""
  while [ "$n" -ge 128 ]; do out="$out$(printf '%02x' $(( (n & 127) | 128 )))"; n=$(( n >> 7 )); done
  printf '%s%02x' "$out" "$n"
}
# Profiles other than folder $1 whose certificate store already holds the
# Ministry root: "folder<TAB>name" lines. (Helium must be closed: it keeps the
# store locked while it runs.)
cert_profiles() {
  [ -f "$UD/Local State" ] || return 0
  local d n
  json list "$UD/Local State" | while IFS='	' read -r d n; do
    [ -n "$d" ] && [ "$d" != "$1" ] && [ -d "$UD/$d" ] && [ ! -L "$UD/$d" ] && [ -f "$UD/$d/ServerCertificate" ] || continue
    [ "$(sqlite3 -readonly -batch -noheader "$UD/$d/ServerCertificate" \
         "SELECT count(*) FROM certificates WHERE sha256hash_hex='$HASH';" 2>/dev/null)" = 1 ] || continue
    printf '%s\t%s\n' "$d" "$n"
  done
}
# «name», «name» from "folder<TAB>name" lines.
names_of() { printf '%s\n' "$1" | cut -f2 | sed 's/.*/«&»/' | paste -sd ',' - | sed 's/,/, /g'; }
# The folder of the profile Helium shows as $1 (exactly one, already opened once).
profile_by_name() {
  local m n
  [ -f "$UD/Local State" ] || die "В Helium ещё нет профилей." "Helium has no profiles yet."
  m=$(json list "$UD/Local State" | awk -F '\t' -v n="$1" '$2 == n { print $1 }')
  n=$(printf '%s' "$m" | grep -c . || true)
  if [ "$n" = 0 ]; then
    die "Профиль «$1» не найден. Профили в Helium: $(json list "$UD/Local State" | cut -f2 | sed 's/.*/«&»/' | paste -sd ',' - | sed 's/,/, /g')." \
        "No profile named \"$1\". Helium's profiles: $(json list "$UD/Local State" | cut -f2 | sed 's/.*/«&»/' | paste -sd ',' - | sed 's/,/, /g')."
  fi
  [ "$n" = 1 ] || die "Профилей с именем «$1» несколько; переименуйте один и запустите команду снова." \
                      "Several profiles are named \"$1\"; rename one and run the command again."
  [ -d "$UD/$m" ] && [ ! -L "$UD/$m" ] && [ -f "$UD/$m/ServerCertificate" ] ||
    die "Профиль «$1» ещё не открывался в Helium. Откройте его один раз и запустите команду снова." \
        "The \"$1\" profile has not been opened in Helium yet. Open it once and run the command again."
  printf '%s' "$m"
}
# Add or update the Ministry root, with the allowed sites, in profile folder $1
# (shown as $2). The store must be the profile's own regular file.
write_cert() {
  local f="$UD/$1/ServerCertificate"
  [ ! -L "$UD/$1" ] && [ ! -L "$f" ] && [ -f "$f" ] && [ "$(stat -f %l "$f")" = 1 ] ||
    die "Хранилище сертификатов профиля «$2» связано с другим файлом; ничего не изменено." \
        "The \"$2\" profile's certificate store is linked to another file; nothing was changed."
  sqlite3 -batch "$f" \
    "INSERT OR REPLACE INTO certificates(sha256hash_hex, der_cert, trust_settings) VALUES ('$HASH', X'$DER', X'$META');"
  [ "$(sqlite3 -batch -noheader -list "$f" "SELECT lower(hex(trust_settings)) FROM certificates WHERE sha256hash_hex='$HASH';")" = "$META" ] ||
    die "Не удалось записать сертификат в профиль «$2»." "Could not write the certificate to the \"$2\" profile."
}
# Only add or update the certificate in the profile folders listed in $1 (one
# per line); names, colours and other settings stay as they are.
update_profiles() {
  local d n names=""
  if [ -n "$(helium_pids)" ]; then
    ask "Helium нужно закрыть на несколько секунд. Открытые вкладки вернутся, только если в настройках при запуске выбрано «Ранее открытые вкладки». Закрыть сейчас? [Y/n] " \
        "Helium must close for a few seconds. Open tabs come back only if \"Continue where you left off\" is chosen in Settings. Close it now? [Y/n] " y ||
      die "Закройте Helium и запустите команду снова." "Quit Helium and run the command again."
    WAS_RUNNING=1
    quit_helium ||
      die "Helium не закрылся. Возможно, он показывает окно с вопросом — закройте Helium вручную и запустите команду снова." \
          "Helium did not quit. It may be showing a question — quit Helium yourself and run the command again."
  fi
  ensure_closed
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    n=$(json get "$UD/Local State" "profile.info_cache.$d.name")
    write_cert "$d" "$n"
    names="${names}${names:+, }«${n}»"
  done <<EOF
$1
EOF
  if [ -n "$(helium_pids)" ] || lock_alive; then
    WAS_RUNNING=0
    die "Helium открыли, пока скрипт работал. Закройте Helium и запустите команду снова." \
        "Helium was opened while the script was running. Quit Helium and run the command again."
  fi
  if [ "$WAS_RUNNING" = 1 ] && [ "$TEST_MODE" = 0 ]; then open -a "$APP" || true; fi
  WAS_RUNNING=0
  say "Готово. Обновлено: $names. Сертификат Минцифры действует там для сайтов .ru, .рф и .su и нескольких сайтов российских банков на .com (список — в README). Имена и другие настройки профилей не менялись." \
      "Done. Updated: $names. The Ministry certificate applies there to .ru, .рф and .su websites and a few Russian banks' .com sites (list in the README). Profile names and other settings were not changed."
}


# Helium (bundle ID net.imput.helium): an explicit HELIUM_APP, else the usual
# places, then wherever Spotlight knows it (not the Trash, disk images or
# backups); a copy found by Spotlight must also pass the publisher checks.
find_helium() {
  if [ -n "${HELIUM_APP:-}" ]; then
    local c=${HELIUM_APP%/}; case $c in /*) ;; *) c="$PWD/$c" ;; esac
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$c/Contents/Info.plist" 2>/dev/null)" = net.imput.helium ] &&
      printf '%s\n' "$c"
    return 0
  fi
  { printf '%s\n' /Applications/Helium.app "$HOME/Applications/Helium.app"
    mdfind "kMDItemCFBundleIdentifier == 'net.imput.helium'" 2>/dev/null; } |
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    c=${c%/}
    case $c in */.Trash/*|/Volumes/*|*Backups.backupdb*) continue ;; esac
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$c/Contents/Info.plist" 2>/dev/null)" = net.imput.helium ] || continue
    case $c in
      /Applications/Helium.app|"$HOME/Applications/Helium.app") ;;
      *) helium_signed "$c" || continue ;;
    esac
    printf '%s\n' "$c"; break
  done || true
}

# Helium was not installed: say how to install it by hand, open its website, stop.
manual_helium() {
  say "Helium не установлен. Скачайте его с сайта https://helium.computer (перетащите в «Программы») и запустите эту команду снова." \
      "Helium is not installed. Download it from https://helium.computer (drag it to Applications) and run this command again."
  [ "$TEST_MODE" = 1 ] || open https://helium.computer/ 2>/dev/null || true
  exit 1
}
# The app at $1 is Helium, intact, signed by its developer (imput LLC, team
# S4Q33XPHB4) and notarized by Apple, as macOS's Gatekeeper checks it.
helium_signed() {
  local info gk nl='
'
  [ -d "$1" ] &&
    [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null)" = net.imput.helium ] &&
    codesign --verify --deep "$1" 2>/dev/null &&
    info=$(codesign -dv "$1" 2>&1) && gk=$(spctl -a -t exec -vv "$1" 2>&1) || return 1
  case "$nl$info$nl" in *"${nl}TeamIdentifier=S4Q33XPHB4${nl}"*) ;; *) return 1 ;; esac
  case "$nl$gk$nl" in *"${nl}source=Notarized Developer ID${nl}"*) ;; *) return 1 ;; esac
}
# Install Helium into folder $1 from its newest official release (the macOS
# downloads helium.computer links to), for this Mac's processor. The app is
# copied out of the disk image into the temporary folder, checked there, and
# only then moved into $1. Returns 1 on any failure, leaving $1 unchanged.
install_helium_dmg() {
  local dest=$1 arch=x86_64 url ver
  [ ! -e "$dest/Helium.app" ] || return 1
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] && arch=arm64
  url=$(curl -fsSIL -o /dev/null -w '%{url_effective}' --connect-timeout 15 --max-time 60 \
        https://github.com/imputnet/helium-macos/releases/latest) || return 1
  ver=${url##*/tag/}
  case $ver in ''|*[!0-9.]*) return 1 ;; esac
  curl -fL --progress-bar --connect-timeout 15 --max-time 1800 -o "$TMP/helium.dmg" \
    "https://github.com/imputnet/helium-macos/releases/download/$ver/helium_${ver}_${arch}-macos.dmg" || return 1
  mkdir -p "$TMP/mnt" || return 1
  # Recorded before attaching, so the exit handler also detaches an image
  # whose attach was interrupted.
  MOUNT=$(cd "$TMP/mnt" && pwd -P) || return 1
  if ! hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$MOUNT" "$TMP/helium.dmg" </dev/null >/dev/null 2>&1; then
    detach_dmg || true; return 1
  fi
  local rc=0
  ditto "$MOUNT/Helium.app" "$TMP/Helium.app" || rc=1
  detach_dmg || true      # if it stays attached, the exit handler tries again
  [ "$rc" = 0 ] || return 1
  say "Проверяю подпись Helium…" "Checking Helium's signature…"
  helium_signed "$TMP/Helium.app" || return 1
  mkdir -p "$dest" && [ ! -e "$dest/Helium.app" ] || return 1
  mv "$TMP/Helium.app" "$dest/Helium.app" || return 1
  # Had a Helium.app appeared at that moment, mv would have put ours inside it.
  if [ -e "$dest/Helium.app/Helium.app" ]; then
    mv "$dest/Helium.app/Helium.app" "$TMP/Helium.app" 2>/dev/null || true
    return 1
  fi
}
# Detach the disk image if it is attached; returns 1 if it stays attached.
detach_dmg() {
  [ -n "$MOUNT" ] || return 0
  if dmg_attached; then
    hdiutil detach -quiet "$MOUNT" 2>/dev/null || hdiutil detach -quiet -force "$MOUNT" 2>/dev/null || true
    ! dmg_attached || return 1
  fi
  MOUNT=""
}
dmg_attached() { mount | grep -F " on $MOUNT (" >/dev/null; }

# PIDs of running Helium instances that use our data folder: every copy of the
# app normally; in test mode only instances started with that folder.
helium_pids() {
  if [ "$TEST_MODE" = 1 ]; then
    # Exactly this folder (the path as a literal, followed by a space or the end).
    local re; re=$(printf '%s' "$UD" | sed 's/[][\.*^$?+(){}|]/\\&/g')
    pgrep -u "$(id -u)" -f -- "--user-data-dir=${re}( |\$)" || true
  else
    json pids net.imput.helium || true
  fi
}
quit_helium() {
  local i=0
  if [ "$TEST_MODE" = 1 ]; then
    helium_pids | xargs kill -TERM 2>/dev/null || true
  else
    # Ask Helium to quit like Cmd+Q, without Apple Events (no Automation prompt).
    json terminate net.imput.helium >/dev/null || true
  fi
  while [ -n "$(helium_pids)" ] && [ "$i" -lt 30 ]; do sleep 1; i=$((i + 1)); done
  [ -z "$(helium_pids)" ]
}
# Chromium's SingletonLock points to "host-pid" while a browser uses the folder.
lock_alive() {
  local l pid
  l=$(readlink "$UD/SingletonLock" 2>/dev/null) || return 1
  pid=${l##*-}
  case $pid in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$pid" 2>/dev/null
}

# Helium must stay closed while its files are changed (also if the user
# starts it from the Dock meanwhile).
ensure_closed() {
  if [ -n "$(helium_pids)" ] || lock_alive; then
    die "Helium открыт или ещё использует свои данные. Закройте Helium и запустите команду снова." \
        "Helium is open or still using its data. Quit Helium and run the command again."
  fi
}
journal_ok() {
  [ -f "$MARK" ] && grep -q '^last=.' "$MARK" && grep -q '^active=\[.*\]$' "$MARK" &&
    grep -Eq '^picker=(true|false|unset)$' "$MARK"
}
# Put back what Helium opens at startup, from the journal; check that it was
# written, then clear the journal (keeping the marker). Returns 1 on failure.
restore_startup() {
  journal_ok || return 0
  if [ -f "$UD/Local State" ]; then
    local last active picker
    last=$(sed -n 's/^last=//p' "$MARK"); active=$(sed -n 's/^active=//p' "$MARK"); picker=$(sed -n 's/^picker=//p' "$MARK")
    json set-startup "$UD/Local State" "$last" "$active" "$picker" >/dev/null 2>&1 || return 1
    [ "$(json check-startup "$UD/Local State" "$last" "$active" "$picker" 2>/dev/null)" = ok ] || return 1
  fi
  : > "$MARK" 2>/dev/null && [ ! -s "$MARK" ] || return 1
  JOURNAL=0
}
# Start Helium headless with the ru profile once (at most 120 s), without the
# macOS Keychain. Fails if Helium had to be stopped or ended with an error.
run_headless() {
  ensure_closed
  "$BIN" --headless=new --user-data-dir="$UD" --profile-directory="$DIR" \
    --no-first-run --use-mock-keychain --dump-dom about:blank >/dev/null 2>&1 &
  HEADLESS_PID=$!
  local i=0 rc=0
  while kill -0 "$HEADLESS_PID" 2>/dev/null && [ "$i" -lt 120 ]; do sleep 1; i=$((i + 1)); done
  if kill -0 "$HEADLESS_PID" 2>/dev/null; then
    rc=1; stop_headless          # too slow: stop it first, then give up
  else
    wait "$HEADLESS_PID" 2>/dev/null || rc=1
    HEADLESS_PID=""
  fi
  return "$rc"
}
stop_headless() {
  [ -n "$HEADLESS_PID" ] || return 0
  local i=0
  if kill -0 "$HEADLESS_PID" 2>/dev/null; then
    kill -TERM "$HEADLESS_PID" 2>/dev/null || true
    while kill -0 "$HEADLESS_PID" 2>/dev/null && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done
    kill -KILL "$HEADLESS_PID" 2>/dev/null || true
  fi
  wait "$HEADLESS_PID" 2>/dev/null || true
  HEADLESS_PID=""
}

# ask RU EN DEFAULT(y|n): returns 0 for yes. Reads from the terminal, so it also
# works when the script itself arrives through a pipe. Only y or yes count as
# yes; Return alone gives the default.
ask() {
  local reply=""
  if [ "${RU_HELIUM_YES:-}" = 1 ]; then return 0; fi
  if [ "$LANG_UI" = ru ]; then printf '%s' "$1"; else printf '%s' "$2"; fi
  # No terminal to ask (e.g. automation): treat as "no".
  if ! read -r reply 2>/dev/null </dev/tty; then echo; return 1; fi
  [ -n "$reply" ] || reply=$3
  case $reply in
    y|Y|yes|Yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

# JSON editing and app control with JavaScript for Automation (built into macOS).
write_json_tool() {
  cat > "$TMP/json.js" <<'JS'
ObjC.import('Foundation');
ObjC.import('AppKit');
function load(p) {
  const s = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null);
  if (s.isNil()) throw new Error('cannot read ' + p);
  return JSON.parse(s.js);
}
function save(p, o) {
  if (!$(JSON.stringify(o)).writeToFileAtomicallyEncodingError(p, true, $.NSUTF8StringEncoding, null))
    throw new Error('cannot write ' + p);
}
function at(o, path) { return path.split('.').reduce((x, k) => (x == null ? undefined : x[k]), o); }
function put(o, path, v) {
  const ks = path.split('.'); let x = o;
  for (const k of ks.slice(0, -1)) { if (typeof x[k] !== 'object' || x[k] === null) x[k] = {}; x = x[k]; }
  x[ks[ks.length - 1]] = v;
}
function apps(id) {
  const a = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(id);
  const r = []; for (let i = 0; i < a.count; i++) r.push(a.objectAtIndex(i)); return r;
}
function run(argv) {
  const [op, file, ...a] = argv;
  if (op === 'pids') return apps(file).map(x => x.processIdentifier).join('\n');
  if (op === 'terminate') { apps(file).forEach(x => x.terminate); return 'ok'; }
  const o = load(file);
  if (op === 'get') { const v = at(o, a[0]); return v == null ? '' : String(v); }
  if (op === 'get-json') { const v = at(o, a[0]); return v == null ? '' : JSON.stringify(v); }
  if (op === 'list') {
    const c = at(o, 'profile.info_cache') || {};
    return Object.keys(c).map(k => k + '\t' + (c[k].name || '')).join('\n');
  }
  if (op === 'set-profile') {
    const [name, color, variant] = a;
    put(o, 'profile.name', name);
    put(o, 'extensions.theme.id', 'user_color_theme_id');
    put(o, 'browser.theme.user_color2', Number(color));
    put(o, 'browser.theme.color_variant2', Number(variant));
    put(o, 'browser.theme.is_grayscale2', false);
    save(file, o); return 'ok';
  }
  if (op === 'set-startup') {
    const [last, active, picker] = a;
    put(o, 'profile.last_used', last);
    put(o, 'profile.last_active_profiles', JSON.parse(active));
    if (picker === 'true' || picker === 'false') put(o, 'profile.show_picker_on_startup', picker === 'true');
    else if (o.profile) delete o.profile.show_picker_on_startup;
    save(file, o); return 'ok';
  }
  if (op === 'check-startup') {
    const [last, active, picker] = a;
    const ok = at(o, 'profile.last_used') === last &&
      JSON.stringify(at(o, 'profile.last_active_profiles')) === JSON.stringify(JSON.parse(active)) &&
      (picker === 'unset' ? at(o, 'profile.show_picker_on_startup') === undefined
                          : at(o, 'profile.show_picker_on_startup') === (picker === 'true'));
    return ok ? 'ok' : 'mismatch';
  }
  if (op === 'set-name') {
    const [dir, name] = a;
    const c = at(o, 'profile.info_cache') || {};
    if (!c[dir]) throw new Error('profile ' + dir + ' missing in Local State');
    c[dir].name = name; c[dir].is_using_default_name = false;
    save(file, o); return 'ok';
  }
  throw new Error('unknown op ' + op);
}
JS
}
json() { osascript -l JavaScript "$TMP/json.js" "$@"; }

on_exit() {
  local code=$?
  trap - EXIT INT TERM HUP
  set +e
  stop_headless
  if ! detach_dmg; then
    say "Образ диска Helium остался подключён: $MOUNT. Его можно извлечь в Finder." \
        "Helium's disk image is still attached: $MOUNT. It can be ejected in Finder." >&2
  fi
  if [ "$JOURNAL" = 1 ] && [ -z "$(helium_pids)" ]; then
    restore_startup
    if [ "$JOURNAL" = 0 ] && { [ -n "$(helium_pids)" ] || lock_alive; }; then JOURNAL=1; fi
  fi
  if [ "$JOURNAL" = 1 ]; then
    say "Не удалось вернуть, с каким профилем открывается Helium. Откройте Helium сами и выберите свой обычный профиль; повторный запуск команды тоже это исправит." \
        "Could not restore which profile Helium opens. Open Helium yourself and choose your usual profile; running the command again also fixes this." >&2
  elif [ "$WAS_RUNNING" = 1 ] && [ "$TEST_MODE" = 0 ] && [ -n "$APP" ]; then
    open -a "$APP"
  fi
  [ -z "$TMP" ] || [ -n "$MOUNT" ] || rm -rf "$TMP"
  exit "$code"
}

main "$@"
