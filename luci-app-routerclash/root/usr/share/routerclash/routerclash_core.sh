#!/bin/bash
. /lib/functions.sh
. /usr/share/routerclash/log.sh
. /usr/share/routerclash/uci.sh
. /usr/share/routerclash/routerclash_curl.sh
. /usr/share/routerclash/routerclash_ps.sh

set_lock() {
   exec 872>"/tmp/lock/routerclash_core.lock" 2>/dev/null
   flock -x 872 2>/dev/null
}

del_lock() {
   flock -u 872 2>/dev/null
   rm -rf "/tmp/lock/routerclash_core.lock" 2>/dev/null
}

normalize_core_type() {
   case "$1" in
      Concord|concord) echo "Concord" ;;
      Meta|meta) echo "Meta" ;;
      *)
         local saved
         saved=$(uci_get_config "core_type" || echo "Meta")
         [ "$saved" = "Concord" ] && echo "Concord" || echo "Meta"
         ;;
   esac
}

resolve_concord_target() {
   local model="$1" dist_arch="" uname_arch=""
   [ -f /etc/openwrt_release ] && dist_arch=$(sed -n "s/^DISTRIB_ARCH='\([^']*\)'.*/\1/p" /etc/openwrt_release 2>/dev/null)
   uname_arch=$(uname -m 2>/dev/null)

   case "$model" in
      linux-amd64*) echo "x86_64-unknown-linux-musl"; return 0 ;;
      linux-arm64*) echo "aarch64-unknown-linux-musl"; return 0 ;;
   esac
   case "$dist_arch" in
      x86_64*) echo "x86_64-unknown-linux-musl"; return 0 ;;
      aarch64_*) echo "aarch64-unknown-linux-musl"; return 0 ;;
   esac
   case "$uname_arch" in
      x86_64) echo "x86_64-unknown-linux-musl"; return 0 ;;
      aarch64|arm64) echo "aarch64-unknown-linux-musl"; return 0 ;;
   esac
   return 1
}

read_concord_cv() {
   local bin="$1" ver_file
   [ -f "$bin" ] || return 0
   ver_file="$(dirname "$bin")/.concord_version"
   if [ -s "$ver_file" ]; then
      tr -d '\r\n' < "$ver_file" 2>/dev/null
      return 0
   fi
   local v
   v=$("$bin" --version 2>/dev/null | head -1 | tr -d '\r\n')
   if [ -n "$v" ]; then
      case "$v" in v*) echo "$v" ;; *) echo "v$v" ;; esac
   fi
}

set_lock
inc_job_counter

restart=0
UPDATE_SUCCESS=0
SWITCH_READY=0
SWITCH_CORE_ON_SUCCESS="${SWITCH_CORE_ON_SUCCESS:-0}"
github_address_mod=$(uci_get_config "github_address_mod" || echo 0)
DIRECT_CORE_URL=""
if [ -n "$2" ] && echo "$2" | grep -qE '^https?://'; then
   DIRECT_CORE_URL="$2"
fi
if [ "$github_address_mod" = "0" ] && [ -z "$DIRECT_CORE_URL" ] && [ -z "$(echo $2 2>/dev/null |grep -E 'http|one_key_update')" ] && [ -z "$(echo $3 2>/dev/null |grep 'http')" ]; then
   LOG_TIP "If the download fails, try setting the CDN in Overwrite Settings - General Settings - GitHub Address Proxy Options"
fi
if [ -z "$DIRECT_CORE_URL" ]; then
   if [ -n "$3" ] && [ "$2" = "one_key_update" ]; then
      github_address_mod="$3"
   fi
   if [ -n "$2" ] && [ "$2" = "one_key_update" ] && [ -z "$3" ]; then
      github_address_mod=0
   fi
   if [ -n "$2" ] && [ "$2" != "one_key_update" ]; then
      github_address_mod="$2"
   fi
   if echo "$github_address_mod" | grep -q "raw\.githubusercontent\.com"; then
      github_address_mod=0
   fi
fi

CORE_TYPE=$(normalize_core_type "$1")
ACTIVE_CORE_TYPE=$(normalize_core_type "")
small_flash_memory=$(uci_get_config "small_flash_memory")
CPU_MODEL=$(uci_get_config "core_version")
RELEASE_BRANCH=$(uci_get_config "release_branch" || echo "master")

if [ "$small_flash_memory" != "1" ]; then
   CORE_DIR="/etc/routerclash/core"
else
   CORE_DIR="/tmp/etc/routerclash/core"
fi
mkdir -p "$CORE_DIR"

if [ "$CORE_TYPE" = "Concord" ]; then
   TARGET_CORE_PATH="$CORE_DIR/concord"
   CORE_CV=$(read_concord_cv "$TARGET_CORE_PATH")
   TMP_FILE="${TARGET_CORE_PATH}.new.$$"
   WORK_DIR="$(dirname "$TARGET_CORE_PATH")/.update.$$"
   mkdir -p "$WORK_DIR"

   CONCORD_TARGET=""
   if [ -z "$DIRECT_CORE_URL" ]; then
      CONCORD_TARGET=$(resolve_concord_target "$CPU_MODEL")
      if [ -z "$CONCORD_TARGET" ]; then
         LOG_ERROR "【Concord】Official builds only support x86_64 and aarch64 (musl); current architecture is unsupported. Place a custom binary at ${TARGET_CORE_PATH} or switch back to Meta."
         rm -rf "$TMP_FILE" "$WORK_DIR" >/dev/null 2>&1
         dec_job_counter_and_restart 0
         del_lock
         exit 0
      fi

      lua /usr/share/routerclash/routerclash_version.lua concord "$github_address_mod" 1 2>/dev/null
      CORE_LV=$(jsonfilter -i /tmp/routerclash_version_history.json -e '@.concord.version' 2>/dev/null)
      if [ -z "$CORE_LV" ]; then
         LOG_ERROR "【Concord】Core Version Check Error, Please Try Again Later..."
         rm -rf "$TMP_FILE" "$WORK_DIR" >/dev/null 2>&1
         dec_job_counter_and_restart 0
         del_lock
         exit 0
      fi
   fi

   if [ -n "$DIRECT_CORE_URL" ] || [ "$CORE_CV" != "$CORE_LV" ] || [ -z "$CORE_CV" ]; then
      LOG_TIP "【Concord】Core Downloading, Please Try to Download and Upload Manually If Fails"
      if [ -n "$DIRECT_CORE_URL" ]; then
         DOWNLOAD_URL="$DIRECT_CORE_URL"
         ASSET_NAME=$(basename "${DOWNLOAD_URL%%\?*}")
         [ -z "$ASSET_NAME" ] && ASSET_NAME="concord"
      else
         TAG_ENCODED=$(printf '%s' "$CORE_LV" | sed 's/+/%2B/g')
         ASSET_VER=$(printf '%s' "$CORE_LV" | sed 's/+/./g')
         ASSET_NAME="concord-${ASSET_VER}-${CONCORD_TARGET}"
         RAW_URL="https://github.com/concord-net/concord/releases/download/${TAG_ENCODED}/${ASSET_NAME}"
         if [ "$github_address_mod" != "0" ] && [ -n "$github_address_mod" ] \
            && [ "$github_address_mod" != "https://cdn.jsdelivr.net/" ] \
            && [ "$github_address_mod" != "https://fastly.jsdelivr.net/" ] \
            && [ "$github_address_mod" != "https://testingcf.jsdelivr.net/" ]; then
            DOWNLOAD_URL="${github_address_mod}${RAW_URL}"
         else
            DOWNLOAD_URL="$RAW_URL"
         fi
      fi

      DOWNLOAD_FILE="$WORK_DIR/$ASSET_NAME"
      retry_count=0
      max_retries=3

      while [ "$retry_count" -lt "$max_retries" ]; do
         retry_count=$((retry_count + 1))
         rm -rf "$DOWNLOAD_FILE" "$TMP_FILE" >/dev/null 2>&1

         SHOW_DOWNLOAD_PROGRESS=1 DOWNLOAD_FILE_CURL "$DOWNLOAD_URL" "$DOWNLOAD_FILE" "$TARGET_CORE_PATH"
         DOWNLOAD_RESULT=$?

         if [ "$DOWNLOAD_RESULT" -eq 0 ]; then
            LOG_TIP "【Concord】Core Download Successful, Start Update..."
            extract_success=true
            extract_err=""
            if [ ! -s "$DOWNLOAD_FILE" ]; then
               extract_success=false
               extract_err="downloaded file is empty"
            elif echo "$ASSET_NAME" | grep -qE '\.(tar\.gz|tgz)$'; then
               extract_err=$(tar zxvfo "$DOWNLOAD_FILE" -C "$WORK_DIR" 2>&1) || extract_success=false
               if [ "$extract_success" = "true" ]; then
                  EXTRACTED_BIN=$(find "$WORK_DIR" -maxdepth 3 -type f -name 'concord' | head -1)
                  if [ -n "$EXTRACTED_BIN" ]; then
                     extract_err=$(mv "$EXTRACTED_BIN" "$TMP_FILE" 2>&1) || extract_success=false
                  else
                     extract_success=false
                     extract_err="concord binary not found in archive"
                  fi
               fi
               rm -rf "$DOWNLOAD_FILE" >/dev/null 2>&1
            else
               extract_err=$(mv "$DOWNLOAD_FILE" "$TMP_FILE" 2>&1) || extract_success=false
            fi

            [ "$extract_success" = "true" ] && { extract_err=$(chmod 0755 "$TMP_FILE" 2>&1) || extract_success=false; }
            if [ "$extract_success" = "true" ]; then
               ver_out=$("$TMP_FILE" --version 2>&1)
               if [ $? -ne 0 ]; then
                  extract_success=false
                  extract_err="$ver_out"
               fi
            fi

            if [ "$extract_success" != "true" ]; then
               if echo "$extract_err" | grep -qE 'libstdc\+\+|libgcc_s|Error loading shared library|No such file or directory'; then
                  LOG_ERROR "【Concord】Core Verification Failed: missing runtime library (install libstdcpp6 via opkg/apk). Detail:【$(echo "$extract_err" | tr '\n' ' ' | head -c 300)】"
                  rm -rf "$TMP_FILE" >/dev/null 2>&1
                  break
               fi
               if [ "$retry_count" -lt "$max_retries" ]; then
                  LOG_ERROR "【$retry_count/$max_retries】【Concord】Core Update Failed:【$(echo "$extract_err" | tr '\n' ' ' | head -c 300)】..."
                  rm -rf "$TMP_FILE" >/dev/null 2>&1
                  sleep 2
                  continue
               else
                  LOG_ERROR "【Concord】Core Update Failed:【$(echo "$extract_err" | tr '\n' ' ' | head -c 300)】..."
                  rm -rf "$TMP_FILE" >/dev/null 2>&1
                  break
               fi
            fi

            mv_err=$(mv -f "$TMP_FILE" "$TARGET_CORE_PATH" 2>&1)
            if [ "$?" = "0" ]; then
               if [ -n "$CORE_LV" ]; then
                  printf '%s\n' "$CORE_LV" > "$(dirname "$TARGET_CORE_PATH")/.concord_version" 2>/dev/null
               elif [ -n "$ver_out" ]; then
                  case "$ver_out" in v*) printf '%s\n' "$ver_out" ;; *) printf 'v%s\n' "$ver_out" ;; esac > "$(dirname "$TARGET_CORE_PATH")/.concord_version" 2>/dev/null
               fi
               LOG_TIP "【Concord】Core Update Successful"
               UPDATE_SUCCESS=1
               break
            else
               if [ "$retry_count" -lt "$max_retries" ]; then
                  LOG_ERROR "【$retry_count/$max_retries】【Concord】Core Move Failed:【$(echo "$mv_err" | tr '\n' ' ' | head -c 300)】"
                  sleep 2
                  continue
               else
                  LOG_ERROR "【Concord】Core Move Failed:【$(echo "$mv_err" | tr '\n' ' ' | head -c 300)】"
                  break
               fi
            fi
         elif [ "$DOWNLOAD_RESULT" -eq 2 ]; then
            LOG_TIP "【Concord】Core Has Not Been Updated, Stop Continuing Operation"
            [ -x "$TARGET_CORE_PATH" ] && SWITCH_READY=1
            break
         else
            if [ "$retry_count" -lt "$max_retries" ]; then
               LOG_ERROR "【$retry_count/$max_retries】【Concord】Core Download Failed, Please Check The Network or Try Again Later..."
               sleep 2
               continue
            else
               LOG_ERROR "【Concord】Core Download Failed, Please Check The Network or Try Again Later"
               break
            fi
         fi
      done
   else
      LOG_TIP "【Concord】Core Has Not Been Updated, Stop Continuing Operation"
      [ -x "$TARGET_CORE_PATH" ] && SWITCH_READY=1
   fi
else
   if [ -z "$DIRECT_CORE_URL" ]; then
      lua /usr/share/routerclash/routerclash_version.lua "$github_address_mod" 2>/dev/null
      CORE_LV=$(jsonfilter -i /tmp/routerclash_version_history.json -e "@.${RELEASE_BRANCH}.latest.core_meta" 2>/dev/null)
      if [ -z "$CORE_LV" ]; then
         LOG_ERROR "【"$CORE_TYPE"】Core Version Check Error, Please Try Again Later..."
         dec_job_counter_and_restart 0
         del_lock
         exit 0
      fi
   fi

   TARGET_CORE_PATH="$CORE_DIR/clash_meta"
   CORE_CV=$($TARGET_CORE_PATH -v 2>/dev/null |awk -F ' ' '{print $3}' |head -1)
   TMP_FILE="${TARGET_CORE_PATH}.new.$$"

   CORE_URL_PATH="$RELEASE_BRANCH/meta"

   # Download and unpack next to the target so tmpfs stays free on low-memory routers.
   # On small-flash devices the target itself lives in /tmp and this changes nothing.
   WORK_DIR="$(dirname "$TARGET_CORE_PATH")/.update.$$"
   mkdir -p "$WORK_DIR"
   DOWNLOAD_FILE="$WORK_DIR/clash_meta.tar.gz"

   if [ -n "$DIRECT_CORE_URL" ] || [ "$CORE_CV" != "$CORE_LV" ] || [ -z "$CORE_CV" ]; then
      if [ "$CPU_MODEL" != 0 ]; then
         LOG_TIP "【"$CORE_TYPE"】Core Downloading, Please Try to Download and Upload Manually If Fails"
         # If $2 is a full download URL, use it directly
         if [ -n "$2" ] && echo "$2" | grep -qE '^https?://'; then
            DOWNLOAD_URL="$2"
         else
            if [ "$github_address_mod" != "0" ]; then
               if [ "$github_address_mod" == "https://cdn.jsdelivr.net/" ] || [ "$github_address_mod" == "https://fastly.jsdelivr.net/" ] || [ "$github_address_mod" == "https://testingcf.jsdelivr.net/" ]; then
                  DOWNLOAD_URL="${github_address_mod}gh/vernesong/OpenClash@core/${CORE_URL_PATH}/clash-${CPU_MODEL}.tar.gz"
               else
                  DOWNLOAD_URL="${github_address_mod}https://raw.githubusercontent.com/vernesong/OpenClash/core/${CORE_URL_PATH}/clash-${CPU_MODEL}.tar.gz"
               fi
            else
               DOWNLOAD_URL="https://raw.githubusercontent.com/vernesong/OpenClash/core/${CORE_URL_PATH}/clash-${CPU_MODEL}.tar.gz"
            fi
         fi

         retry_count=0
         max_retries=3

         while [ "$retry_count" -lt "$max_retries" ]; do
            retry_count=$((retry_count + 1))

            rm -rf "$DOWNLOAD_FILE" "$TMP_FILE" >/dev/null 2>&1

            SHOW_DOWNLOAD_PROGRESS=1 DOWNLOAD_FILE_CURL "$DOWNLOAD_URL" "$DOWNLOAD_FILE" "$TARGET_CORE_PATH"
            DOWNLOAD_RESULT=$?

            if [ "$DOWNLOAD_RESULT" -eq 0 ]; then
               gzip_test_err=$(gzip -t "$DOWNLOAD_FILE" 2>&1)

               if [ "$?" -eq 0 ]; then
                  LOG_TIP "【"$CORE_TYPE"】Core Download Successful, Start Update..."
                  extract_success=true
                  extract_err=""
                  [ -s "$DOWNLOAD_FILE" ] && {
                     extract_err=$(tar zxvfo "$DOWNLOAD_FILE" -C "$WORK_DIR" 2>&1) || extract_success=false
                     [ "$extract_success" = "true" ] && { extract_err=$(mv "$WORK_DIR/clash" "$TMP_FILE" 2>&1) || extract_success=false; }
                     rm -rf "$DOWNLOAD_FILE" >/dev/null 2>&1
                     [ "$extract_success" = "true" ] && { extract_err=$(chmod 4755 "$TMP_FILE" 2>&1) || extract_success=false; }
                     [ "$extract_success" = "true" ] && { extract_err=$("$TMP_FILE" -v 2>&1) || extract_success=false; }
                  }

                  if [ "$extract_success" != "true" ]; then
                     if [ "$retry_count" -lt "$max_retries" ]; then
                        LOG_ERROR "【$retry_count/$max_retries】【"$CORE_TYPE"】Core Update Failed:【$(echo "$extract_err" | tr '\n' ' ' | head -c 300)】..."
                        rm -rf "$TMP_FILE" >/dev/null 2>&1
                        sleep 2
                        continue
                     else
                        LOG_ERROR "【"$CORE_TYPE"】Core Update Failed:【$(echo "$extract_err" | tr '\n' ' ' | head -c 300)】..."
                        rm -rf "$TMP_FILE" >/dev/null 2>&1
                        break
                     fi
                  fi

                  mv_err=$(mv -f "$TMP_FILE" "$TARGET_CORE_PATH" 2>&1)

                  if [ "$?" == "0" ]; then
                     LOG_TIP "【"$CORE_TYPE"】Core Update Successful"
                     UPDATE_SUCCESS=1
                     break
                  else
                     if [ "$retry_count" -lt "$max_retries" ]; then
                        LOG_ERROR "【$retry_count/$max_retries】【"$CORE_TYPE"】Core Move Failed:【$(echo "$mv_err" | tr '\n' ' ' | head -c 300)】"
                        sleep 2
                        continue
                     else
                        LOG_ERROR "【"$CORE_TYPE"】Core Move Failed:【$(echo "$mv_err" | tr '\n' ' ' | head -c 300)】"
                        break
                     fi
                  fi
               else
                  if [ "$retry_count" -lt "$max_retries" ]; then
                     LOG_ERROR "【$retry_count/$max_retries】【"$CORE_TYPE"】Core Verification Failed:【$(echo "$gzip_test_err" | tr '\n' ' ' | head -c 300)】"
                     sleep 2
                     continue
                  else
                     LOG_ERROR "【"$CORE_TYPE"】Core Verification Failed:【$(echo "$gzip_test_err" | tr '\n' ' ' | head -c 300)】"
                     break
                  fi
               fi
            elif [ "$DOWNLOAD_RESULT" -eq 2 ]; then
               LOG_TIP "【"$CORE_TYPE"】Core Has Not Been Updated, Stop Continuing Operation"
               [ -x "$TARGET_CORE_PATH" ] && SWITCH_READY=1
               break
            else
               if [ "$retry_count" -lt "$max_retries" ]; then
                  LOG_ERROR "【$retry_count/$max_retries】【"$CORE_TYPE"】Core Download Failed, Please Check The Network or Try Again Later..."
                  sleep 2
                  continue
               else
                  LOG_ERROR "【"$CORE_TYPE"】Core Download Failed, Please Check The Network or Try Again Later"
                  break
               fi
            fi
         done
      else
         LOG_WARN "No Compiled Version Selected, Please Select In Update Page And Try Again!"
      fi
   else
      LOG_TIP "【"$CORE_TYPE"】Core Has Not Been Updated, Stop Continuing Operation"
      [ -x "$TARGET_CORE_PATH" ] && SWITCH_READY=1
   fi
fi

rm -rf "$TMP_FILE" "$WORK_DIR" >/dev/null 2>&1
dec_job_counter_and_restart 0
if [ "$SWITCH_CORE_ON_SUCCESS" = "1" ] && { [ "$UPDATE_SUCCESS" = "1" ] || [ "$SWITCH_READY" = "1" ]; } && [ -x "$TARGET_CORE_PATH" ]; then
   uci -q set routerclash.config.core_type="$CORE_TYPE"
   uci -q commit routerclash
   rm -f /tmp/routerclash.change >/dev/null 2>&1
   if [ "$(unify_ps_prevent)" -eq 0 ] && pidof clash >/dev/null 2>&1; then
      LOG_TIP "【$CORE_TYPE】Core Ready, Switching And Restarting..."
      del_lock
      /etc/init.d/routerclash restart >/dev/null 2>&1
      exit 0
   else
      LOG_TIP "【$CORE_TYPE】Core Ready And Selected"
   fi
elif [ "$UPDATE_SUCCESS" = "1" ] && [ "$CORE_TYPE" = "$ACTIVE_CORE_TYPE" ] && [ "$(unify_ps_prevent)" -eq 0 ]; then
   # A new binary only needs the core process replaced; only bounce if the updated core is active.
   /etc/init.d/routerclash core_restart >/dev/null 2>&1
fi
del_lock
