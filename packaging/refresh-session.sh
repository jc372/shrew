# After Shrew is installed, upgraded or removed: close any Shrew still running from the old files, and restart Plasma's
# shell so the tray loads the new widget (Plasma keeps a widget's QML loaded until it restarts). Shared by the Arch
# install file, the DEB and RPM scripts and a CMake install; each calls shrew_refresh_sessions. POSIX sh, no bashisms.
# As root it reaches every logged-in user; as a user, only that user. Every step may fail without failing the install.

shrew_refresh_user() {
    user=$1
    uid=$(id -u "$user" 2>/dev/null) || return 0
    # The native app's process is named shrew; the Python app (0.1.2 and older) ran share/shrew/shrew.py. A window left
    # running would load the new QML pages into the old program.
    pkill -TERM -u "$uid" -x shrew 2>/dev/null
    pkill -TERM -u "$uid" -f '/share/shrew/shrew\.py' 2>/dev/null
    if [ "$(id -u)" = 0 ]; then
        set -- systemctl --user -M "$user@"
    else
        set -- systemctl --user
    fi
    # Only a running shell is restarted; it reappears within a few seconds with the new tray widget.
    "$@" try-restart plasma-plasmashell.service >/dev/null 2>&1
    return 0
}

shrew_refresh_sessions() {
    command -v systemctl >/dev/null 2>&1 || return 0
    if [ "$(id -u)" != 0 ]; then
        shrew_refresh_user "$(id -un)"
        return 0
    fi
    for user in $(loginctl list-users --no-legend 2>/dev/null | awk '{print $2}' | sort -u); do
        shrew_refresh_user "$user"
    done
    return 0
}
