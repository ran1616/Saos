#!/bin/sh
# droid-hal-linkerconfig.sh - add hybris library directories to the Android
# linker default namespace search/permitted paths in every known linkerconfig
# output. Idempotent, atomic, and ALWAYS exits 0 (called from Android init
# .rc triggers where a non-zero status would be treated as a boot failure).
#
# The 7 path entries keep the literal "${LIB}" token on purpose: the Android
# linker expands it to lib/ or lib64/ per calling binary - the shell must
# NOT expand it.

# add_search_line CFG LINE - insert after the search.paths assignment, or
# append at the end when no assignment line exists. Skips when already there.
add_search_line() {
  _cfg=$1
  _line=$2
  grep -qF -- "$_line" "$_cfg" && return 0
  if grep -q '^namespace\.default\.search\.paths[[:space:]]*=' "$_cfg"; then
    awk -v line="$_line" '
      !done && /^namespace\.default\.search\.paths[[:space:]]*=/ {
        print
        print line
        done=1
        next
      }
      { print }
    ' "$_cfg" > "${_cfg}.tmp" && mv "${_cfg}.tmp" "$_cfg"
  else
    printf '\n%s\n' "$_line" >> "$_cfg"
  fi
}

# add_permitted_line CFG LINE - same as add_search_line for permitted.paths.
add_permitted_line() {
  _cfg=$1
  _line=$2
  grep -qF -- "$_line" "$_cfg" && return 0
  if grep -q '^namespace\.default\.permitted\.paths[[:space:]]*=' "$_cfg"; then
    awk -v line="$_line" '
      !done && /^namespace\.default\.permitted\.paths[[:space:]]*=/ {
        print
        print line
        done=1
        next
      }
      { print }
    ' "$_cfg" > "${_cfg}.tmp" && mv "${_cfg}.tmp" "$_cfg"
  else
    printf '\n%s\n' "$_line" >> "$_cfg"
  fi
}

for _cfg in /linkerconfig/bootstrap/ld.config.txt \
            /linkerconfig/default/ld.config.txt \
            /linkerconfig/ld.config.txt; do
  [ -f "$_cfg" ] || continue

  for _p in '/usr/libexec/droid-hybris/system/${LIB}' \
            '/vendor/${LIB}' \
            '/vendor/${LIB}/hw' \
            '/odm/${LIB}' \
            '/apex/com.android.runtime/${LIB}/bionic' \
            '/apex/com.android.vndk.v30/${LIB}' \
            '/apex/com.android.i18n/${LIB}'; do
    add_search_line "$_cfg" "namespace.default.search.paths += $_p"
    add_permitted_line "$_cfg" "namespace.default.permitted.paths += $_p"
  done

  chmod 644 "$_cfg" 2>/dev/null || true
done

exit 0
