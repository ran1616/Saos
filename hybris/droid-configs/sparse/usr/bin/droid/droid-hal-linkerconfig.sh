#!/bin/sh
# droid-hal-linkerconfig.sh - section-aware patcher for the Android 11
# linkerconfig outputs. Adds the hybris system library directory to the
# linker default namespace search/permitted paths WITHOUT ever touching
# the [vendor] namespace search paths (vendor binaries MUST keep loading
# the VNDK libbinder.so, not the system one). Idempotent, atomic, and
# ALWAYS exits 0 (called from Android init .rc triggers where a non-zero
# status would be treated as a boot failure).
#
# All path entries keep the literal "${LIB}" token on purpose: the Android
# linker expands it to lib/ or lib64/ per calling binary - neither the shell
# nor awk must expand it.
#
# Layout rules applied to every candidate ld.config.txt:
#   1. "dir.system = /usr/libexec/droid-hybris/system/bin/" is inserted
#      immediately before the first [section] header when missing.
#   2. Inside [system] ONLY: 8 namespace.default.search.paths += and 8
#      namespace.default.permitted.paths += entries right after the
#      corresponding assignment lines (or at the end of the section when
#      the assignment line is missing).
#   3. Inside [vendor], [product], [unrestricted] ONLY: a single
#      namespace.default.permitted.paths += entry for the hybris system
#      dir. [vendor] search.paths is NEVER modified.
#
# The awk program reads the config twice (NR==FNR pass records which
# exact lines already exist per section; the second pass emits the file
# and inserts only the missing lines), which keeps repeated runs 100%
# idempotent without any bash arrays or non-POSIX extensions.

for _cfg in /linkerconfig/bootstrap/ld.config.txt \
            /linkerconfig/default/ld.config.txt \
            /linkerconfig/ld.config.txt; do
  [ -f "$_cfg" ] || continue

  if awk '
    BEGIN {
      n = 8
      p[1] = "/usr/libexec/droid-hybris/system/${LIB}"
      p[2] = "/vendor/${LIB}"
      p[3] = "/vendor/${LIB}/hw"
      p[4] = "/odm/${LIB}"
      p[5] = "/apex/com.android.runtime/${LIB}/bionic"
      p[6] = "/apex/com.android.art/${LIB}"
      p[7] = "/apex/com.android.i18n/${LIB}"
      p[8] = "/apex/com.android.vndk.v30/${LIB}"
      hybris = "namespace.default.permitted.paths += /usr/libexec/droid-hybris/system/${LIB}"
      dirline = "dir.system = /usr/libexec/droid-hybris/system/bin/"
    }
    function norm(l) {
      gsub(/\r$/, "", l)
      gsub(/[ \t]+/, " ", l)
      sub(/ $/, "", l)
      return l
    }
    function getsec(l) {
      sub(/^\[/, "", l)
      sub(/\].*$/, "", l)
      return l
    }
    function flushsec(sec,   i, t) {
      if (sec == "system") {
        if (!searchdone) {
          for (i = 1; i <= n; i++) {
            t = "namespace.default.search.paths += " p[i]
            if (!((sec, t) in seen)) print t
          }
        }
        if (!permdone[sec]) {
          for (i = 1; i <= n; i++) {
            t = "namespace.default.permitted.paths += " p[i]
            if (!((sec, t) in seen)) print t
          }
        }
      } else if (sec == "vendor" || sec == "product" || sec == "unrestricted") {
        if (!permdone[sec] && !((sec, hybris) in seen)) print hybris
      }
    }
    FNR == 1 { section = "" }
    NR == FNR {
      l = norm($0)
      if (l ~ /^\[/) {
        section = getsec(l)
        next
      }
      if (l == dirline) dirlineseen = 1
      seen[section, l] = 1
      next
    }
    {
      if ($0 ~ /^\[/) {
        if (!dirlineseen && !dirdone) {
          print dirline
          dirdone = 1
        }
        flushsec(section)
        print
        section = getsec($0)
        next
      }
      if (section == "system") {
        if ($0 ~ /^namespace\.default\.search\.paths[[:space:]]*=/ && !searchdone) {
          print
          for (i = 1; i <= n; i++) {
            t = "namespace.default.search.paths += " p[i]
            if (!((section, t) in seen)) print t
          }
          searchdone = 1
          next
        }
        if ($0 ~ /^namespace\.default\.permitted\.paths[[:space:]]*=/ && !permdone[section]) {
          print
          for (i = 1; i <= n; i++) {
            t = "namespace.default.permitted.paths += " p[i]
            if (!((section, t) in seen)) print t
          }
          permdone[section] = 1
          next
        }
      } else if (section == "vendor" || section == "product" || section == "unrestricted") {
        if ($0 ~ /^namespace\.default\.permitted\.paths[[:space:]]*=/ && !permdone[section]) {
          print
          if (!((section, hybris) in seen)) print hybris
          permdone[section] = 1
          next
        }
      }
      print
    }
    END {
      if (!dirlineseen && !dirdone) print dirline
      flushsec(section)
    }
  ' "$_cfg" "$_cfg" > "${_cfg}.tmp"; then
    mv "${_cfg}.tmp" "$_cfg"
  else
    rm -f "${_cfg}.tmp"
  fi

  chmod 644 "$_cfg" 2>/dev/null || true
done

exit 0
