# PXDE::Session

Start and supervise a PXDE desktop session. This is the first development
checkpoint, not a complete desktop session.

Requires Linux, Perl 5.36 or newer, and Linux::Event 0.120 or newer.
No graphical libraries are required.

## Build and test

    perl Makefile.PL
    make
    make test

Tests use mock Perl child processes. They never start a window manager,
change X11 properties, or connect to your running desktop.

## Check settings

    perl -Mblib bin/pxde-session --check

The default action prints settings without starting any program.
Settings come from $XDG_CONFIG_HOME/pxde/session.json, or
~/.config/pxde/session.json if XDG_CONFIG_HOME is not an absolute path.
If that file is missing, built-in defaults are used. An explicit missing
file is an error. Use --config FILE to choose a different file.

Example settings:

    {
      "window_manager": ["xfwm4"],
      "shutdown_timeout": 5
    }

The command is a list of arguments, not a shell command. The timeout
is in seconds and must be between 0.01 and 60.

## Safe lifecycle test

Create a temporary file with a mock command:

    config=$(mktemp)
    printf '%s\n' '{"window_manager":["/bin/sleep","60"],"shutdown_timeout":1}' > "$config"
    perl -Mblib bin/pxde-session --config "$config" --run
    rm -f "$config"

Press Ctrl+C to stop the mock. The session sends TERM and waits for its
exit event. If the child does not exit in time, the session sends KILL
using the child's pidfd. No periodic checks are needed.

In this development version --run requires an explicit config file.
Do not run XFWM4 on your current display. Real X11 tests will use a
disposable Xvfb server. The session does not yet check whether another
window manager owns the display.

## Development status

The session manages one direct foreground child. It returns that child's
exit status unless shutdown was requested. It does not manage child
descendants or restart failed programs yet. Service readiness, panel
startup, autostart, and display manager support are later milestones.

See perldoc PXDE::Session and perldoc PXDE::Session::Config for the API.

## License

MIT. Copyright 2026 Joshua S. Day.
