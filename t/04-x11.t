use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use PXDE::Session;
use PXDE::Session::Config;
use lib 't';
use PXDESessionTestDisplay;
use PXDESessionTestBus;

unless (eval { require PXDE::XCB; PXDE::XCB->VERSION('0.001'); 1 }) {
    die "PXDE::XCB required\n" if $ENV{PXDE_SESSION_REQUIRE_X11};
    plan skip_all => 'Install PXDE::XCB for X11 tests';
}
my ($wm) = grep { -f $_ && -x $_ }
    map { "$_/xfwm4" } split /:/, ($ENV{PATH} // '');
unless ($wm) {
    die "xfwm4 required\n" if $ENV{PXDE_SESSION_REQUIRE_X11};
    plan skip_all => 'Install xfwm4 for X11 tests';
}
my $home = tempdir(CLEANUP => 1);
local $ENV{HOME} = $home;
local $ENV{XDG_CONFIG_HOME} = "$home/config";
local $ENV{XDG_CACHE_HOME} = "$home/cache";
local $ENV{XDG_DATA_HOME} = "$home/data";
local $ENV{XDG_RUNTIME_DIR} = "$home/runtime";
mkdir $ENV{XDG_RUNTIME_DIR}, 0700 or die $!;
local $ENV{DBUS_SESSION_BUS_ADDRESS};
delete $ENV{DBUS_SESSION_BUS_ADDRESS};
local $ENV{DBUS_SESSION_BUS_PID};
delete $ENV{DBUS_SESSION_BUS_PID};
local $ENV{DBUS_STARTER_ADDRESS};
delete $ENV{DBUS_STARTER_ADDRESS};
local $ENV{DBUS_STARTER_BUS_TYPE};
delete $ENV{DBUS_STARTER_BUS_TYPE};
local $ENV{XFCONF_RUN_IN_TEST_MODE} = 0;
delete $ENV{XFCONF_RUN_IN_TEST_MODE};
local $ENV{SESSION_MANAGER};
delete $ENV{SESSION_MANAGER};
local $ENV{XAUTHORITY};
delete $ENV{XAUTHORITY};
# Xfconf needs a working bus, but must never use the live desktop bus.
my $display = PXDESessionTestDisplay->start;
local $ENV{DISPLAY} = $display->display;
local $ENV{WAYLAND_DISPLAY};
delete $ENV{WAYLAND_DISPLAY};
my $bus = PXDESessionTestBus->start;
local $ENV{DBUS_SESSION_BUS_ADDRESS} = $bus->address;

sub config ($cmd, $timeout = 10) {
    PXDE::Session::Config->new(x11 => 1, window_manager => $cmd,
        startup_timeout => $timeout, shutdown_timeout => 0.2)
}

my $s = PXDE::Session->new(config => config([$^X, '-e', 'sleep 60'], 0.05));
is($s->run, 1, 'missing manager readiness times out');
is($s->child_pid, undef, 'timed out child collected');

$s = PXDE::Session->new(config => config([$^X, '-e', 'exit 0']));
is($s->run, 1, 'exit before readiness fails');

my $other = PXDE::XCB->new;
$other->select_input($other->screen->{root}, 1 << 20);
$s = PXDE::Session->new(config => config([$^X, '-e', 'die "must not run"']));
ok(!eval { $s->start; 1 }, 'existing manager refused');
like("$@", qr/already running/, 'specific preflight error');
is($s->child_pid, undef, 'no child started');
$other->close;

my $ready = 0;
$s = PXDE::Session->new(config => config([$wm, '--compositor=off']),
    on_ready => sub ($session) {
        $ready++;
        is($session->state, 'running', 'real XFWM4 became ready');
        $session->stop;
    });
$s->start;
is($s->state, 'starting', 'wait for X11 readiness');
is($s->run, 0, 'real XFWM4 shutdown');
is($ready, 1, 'ready called exactly once');
is($s->child_pid, undef, 'real manager reaped');
my ($service) = grep { -f $_ && -x $_ }
    map { "$_/pxde-service" } split /:/, ($ENV{PATH} // '');
SKIP: {
    unless ($service && eval { require PXDE::Service::Client; 1 } && $< != 0) {
        die "Development PXDE::Service required\n" if $ENV{PXDE_SESSION_REQUIRE_SERVICE};
        skip 'Development PXDE::Service not installed', 4;
    }
    my $cfg = PXDE::Session::Config->new(x11 => 1,
        window_manager => [$wm, '--compositor=off'], service_command => [$service],
        startup_timeout => 20, shutdown_timeout => 5);
    my $called = 0;
    $s = PXDE::Session->new(config => $cfg, on_ready => sub ($session) {
        $called++;
        $session->stop;
    });
    is($s->run, 0, 'combined X11 and service session');
    is($called, 1, 'combined session reached readiness');
    is($s->service_pid, undef, 'combined service reaped');
    is($s->child_pid, undef, 'combined manager reaped');
}
$bus->stop;
$display->stop;
done_testing;
