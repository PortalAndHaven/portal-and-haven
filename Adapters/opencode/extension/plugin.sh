#!/bin/sh
# Adds the file plugin.js to the plugins of OpenCode, and removes only that file again. An alias in the
# start files of the user, such as cp="cp -i", does not count in this script.
#
# Usage: plugin.sh <check|add|update|remove>
# "check" ends with 0 when OpenCode has the file, and with 1 when it does not.

here=$(/usr/bin/dirname "$0")
folder="${OPENCODE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}/plugins"
file="$folder/{{haven}}.js"

# The user can change the settings folder of OpenCode later. So Haven keeps the place of its file.
memory="$here/../.opencode.place"
earlier=$(/bin/cat "$memory" 2>/dev/null)

is_of_haven() {
    [ -f "$1" ] && /usr/bin/grep -q '^// Haven added this file' "$1"
}

reload() {
    [ "$(opencode service status)" = stopped ] || opencode reload
}

# OpenCode never sees half a file, and a link in the place of the file is replaced and not followed.
write() {
    new="$folder/.{{haven}}.new"
    /bin/mkdir -p "$folder" && /bin/cp -f "$here/plugin.js" "$new" && /bin/mv -fh "$new" "$file" && printf '%s\n' "$file" >"$memory"
}

remove_the_earlier_file() {
    if [ -n "$earlier" ] && [ "$earlier" != "$file" ] && is_of_haven "$earlier"; then
        /bin/rm -f "$earlier"
    fi
}

case $1 in
check)
    is_of_haven "$file"
    ;;
add)
    # OpenCode 1 does not start anymore with this file.
    version=$(opencode --version | /usr/bin/tr -cd '0-9.')
    [ "${version%%.*}" -ge 2 ] || exit 1
    if [ -e "$file" ] && ! is_of_haven "$file"; then
        echo "$file is a file of the user."
        exit 1
    fi
    remove_the_earlier_file
    write && reload
    ;;
update)
    remove_the_earlier_file
    write && reload
    ;;
remove)
    remove_the_earlier_file
    if is_of_haven "$file"; then
        /bin/rm -f "$file"
    fi
    /bin/rm -f "$memory"
    reload
    ;;
*)
    exit 2
    ;;
esac
