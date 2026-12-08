#!/bin/sh
# Run from the source checkout after make. This is a manual test helper.
set -eu

die() { printf '%s\n' "$*" >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || die "Run as your desktop user, not root"
[ -n "${DISPLAY:-}" ] || die "Run from an existing X11 desktop"
[ -f bin/pxde-session ] && [ -d blib/lib ] || die "Run from the built PXDE::Session source folder"

number=${1:-100}
screen=${2:-1280x800}
case "$number" in ''|*[!0-9]*) die "Display number must be numeric";; esac
case "$screen" in ''|*[!0-9x]*) die "Use a screen size such as 1280x800";; esac
# The optional development mode names built checkouts explicitly, so the
# session cannot accidentally pick an installed panel or launcher.
dev=0
if [ "$#" -gt 2 ]; then
    shift 2
    [ "$#" -eq 4 ] || [ "$#" -eq 5 ] || die "Usage: sh tools/nested-session.sh DISPLAY WIDTHxHEIGHT --theme-dev DESKTOP PANEL LAUNCHER [THEME]"
    [ "$1" = "--theme-dev" ] || die "Expected --theme-dev"
    shift
    dev=1
    desktop_src=$(cd "$1" && pwd -P) || die "Desktop checkout not found: $1"
    panel_src=$(cd "$2" && pwd -P) || die "Panel checkout not found: $2"
    launcher_src=$(cd "$3" && pwd -P) || die "Launcher checkout not found: $3"
    theme_input=${4:-$desktop_src/themes/flightdeck}
    PXDE_THEME_DIR=$(cd "$theme_input" && pwd -P) || die "Theme directory not found: $theme_input"
    export PXDE_THEME_DIR
    for file in desktop/desktop.rml desktop/desktop.rcss panel/panel.rml panel/panel.rcss \
        launcher/launcher.rml launcher/launcher.rcss session-menu/session-menu.rml session-menu/session-menu.rcss; do
        [ -r "$PXDE_THEME_DIR/$file" ] || die "Missing theme file: $PXDE_THEME_DIR/$file"
    done
    [ -f "$desktop_src/bin/pxde-desktop" ] && [ -f "$desktop_src/blib/lib/PXDE/Desktop/Theme.pm" ] || die "Build the desktop checkout first"
    [ -f "$panel_src/bin/pxde-panel" ] && [ -f "$panel_src/blib/lib/PXDE/Panel/View.pm" ] || die "Build the panel checkout first"
    [ -f "$launcher_src/blib/lib/PXDE/Launcher/View.pm" ] || die "Build the launcher checkout first"
fi
case "$DISPLAY" in ":$number"|":$number."*|"unix:$number"|"unix:$number."*) die "Choose a display other than your host display";; esac
[ ! -e "/tmp/.X$number-lock" ] && [ ! -e "/tmp/.X11-unix/X$number" ] ||
    die "Display :$number is already in use; choose another number"

for program in Xephyr xauth xdpyinfo dbus-run-session mcookie timeout perl xfwm4 pxde-service xterm; do
    command -v "$program" >/dev/null 2>&1 || die "Missing program: $program"
done
if [ "$dev" -eq 0 ]; then
    command -v pxde-panel >/dev/null 2>&1 || die "Missing program: pxde-panel"
else
    # Verify actual module and theme resolution before opening an X server.
    # -I paths are also used in the component commands below.
    perl -I"$desktop_src/blib/lib" -I"$panel_src/blib/lib" -I"$launcher_src/blib/lib" \
        -MPXDE::Desktop::Theme -MPXDE::Panel::View -MPXDE::Launcher::View \
        -e '
        my $root = $ENV{PXDE_THEME_DIR};
        my @checks = (
            ["Desktop", PXDE::Desktop::Theme->new->dir, "$root/desktop"],
            ["Panel", PXDE::Panel::View->document_path, "$root/panel/panel.rml"],
            ["Launcher", PXDE::Launcher::View->document_path, "$root/launcher/launcher.rml"],
            ["Session menu", PXDE::Panel::View->document_path("session-menu"), "$root/session-menu/session-menu.rml"],
        );
        for my $item (@checks) {
            die "$item->[0] did not select the requested theme: $item->[1]\n" unless $item->[1] eq $item->[2];
            print "$item->[0] theme: $item->[1]\n";
        }
        PXDE::Desktop::Theme->new->source;
        PXDE::Panel::View->document(launcher => 1, session_menu => 1);
        for my $module (qw(PXDE/Desktop/Theme.pm PXDE/Panel/View.pm PXDE/Launcher/View.pm)) {
            print "$module loaded from $INC{$module}\n";
        }
        ' || die "Theme preflight failed. Build the feature/shared-themes branches."
fi

# Keep the host DISPLAY, HOME and XAUTHORITY for Xephyr itself.
# Only clients inside the nested display get the isolated environment.
base=$(mktemp -d /tmp/pxde-nested.XXXXXXXX)
xephyr=
cleanup() {
    if [ -n "$xephyr" ]; then
        kill "$xephyr" 2>/dev/null || :
        wait "$xephyr" 2>/dev/null || :
    fi
    rm -rf -- "$base"
}
trap cleanup 0
trap 'exit 130' INT
trap 'exit 143' TERM HUP
umask 077
mkdir "$base/home" "$base/config" "$base/cache" "$base/data" "$base/runtime" \
    "$base/system" "$base/config/autostart"
touch "$base/authority"
xauth -f "$base/authority" add ":$number" MIT-MAGIC-COOKIE-1 "$(mcookie)"
Xephyr ":$number" -screen "$screen" -nolisten tcp -noreset \
    -auth "$base/authority" >"$base/xephyr.log" 2>&1 &
xephyr=$!
ready=0
# Bounded readiness check for this test helper only.
attempt=0
while [ "$attempt" -lt 100 ]; do
    attempt=$((attempt + 1))
    kill -0 "$xephyr" 2>/dev/null || { cat "$base/xephyr.log" >&2; die "Xephyr stopped"; }
    if DISPLAY=":$number" XAUTHORITY="$base/authority" timeout 1 xdpyinfo >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 0.1
done
[ "$ready" -eq 1 ] || { cat "$base/xephyr.log" >&2; die "Xephyr did not become ready"; }

if [ "$dev" -eq 1 ]; then
    perl -MJSON::PP -e '
        my ($desktop, $panel, $launcher) = @ARGV;
        print JSON::PP->new->utf8->pretty->encode({
            window_manager => ["xfwm4", "--compositor=off"],
            service_command => ["pxde-service", "--icon-theme", "Tango"],
            components => [
                { name => "desktop", command => [
                    $^X, "-I$desktop/blib/lib", "-I$desktop/blib/arch",
                    "$desktop/bin/pxde-desktop", "--desktop"],
                    restart_limit => 3, restart_delay => 1 },
                { name => "panel", command => [
                    $^X, "-I$panel/blib/lib", "-I$panel/blib/arch",
                    "-I$launcher/blib/lib", "-I$launcher/blib/arch",
                    "$panel/bin/pxde-panel", "--service"],
                    restart_limit => 3, restart_delay => 1 },
            ],
            autostart => 1,
        });
    ' "$desktop_src" "$panel_src" "$launcher_src" >"$base/session.json"
else
    cat >"$base/session.json" <<'JSON'
{
  "window_manager": ["xfwm4", "--compositor=off"],
  "service_command": ["pxde-service", "--icon-theme", "Tango"],
  "autostart": 1
}
JSON
fi
cat >"$base/config/autostart/test-terminal.desktop" <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=PXDE test terminal
Exec=xterm -title "PXDE test terminal"
OnlyShowIn=PXDE;
DESKTOP

printf '\nNested PXDE display: :%s\nPrivate runtime: %s/runtime\n' "$number" "$base"
printf 'To log out from another terminal in this source folder:\n'
printf '  XDG_RUNTIME_DIR=%s/runtime perl -Mblib bin/pxde-session --logout\n\n' "$base"

# Use the current Perlbrew PATH, but do not inherit the host desktop bus,
# authentication cookie, config folders, Wayland display or session manager.
# This is isolation for development, not a security sandbox.
env -u DBUS_SESSION_BUS_ADDRESS -u DBUS_SESSION_BUS_PID -u DBUS_STARTER_ADDRESS \
    -u DBUS_STARTER_BUS_TYPE -u SESSION_MANAGER -u WAYLAND_DISPLAY \
    -u XDG_ACTIVATION_TOKEN -u DESKTOP_STARTUP_ID \
    HOME="$base/home" XDG_CONFIG_HOME="$base/config" XDG_CONFIG_DIRS="$base/system" \
    XDG_CACHE_HOME="$base/cache" XDG_DATA_HOME="$base/data" XDG_RUNTIME_DIR="$base/runtime" \
    DISPLAY=":$number" XAUTHORITY="$base/authority" SDL_VIDEODRIVER=x11 LIBGL_ALWAYS_SOFTWARE=1 \
    dbus-run-session -- perl -Mblib bin/pxde-session --session --config "$base/session.json"
