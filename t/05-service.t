use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use Linux::Event::Kernel::Timer;
use PXDE::Session;
use PXDE::Session::Config;
my ($service) = grep { -f $_ && -x $_ }
    map { "$_/pxde-service" } split /:/, ($ENV{PATH} // '');
unless ($service && eval { require PXDE::Service::Client; 1 } && $< != 0) {
    die "Install development PXDE::Service and run as a normal user\n"
        if $ENV{PXDE_SESSION_REQUIRE_SERVICE};
    plan skip_all => 'Install development PXDE::Service for service tests';
}
my $dir = tempdir(CLEANUP => 1);
chmod 0700, $dir or die $!;
local $ENV{XDG_RUNTIME_DIR} = $dir;
local $ENV{HOME} = $dir;
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_DATA_HOME} = "$dir/data";
local $ENV{XDG_CACHE_HOME} = "$dir/cache";
local $ENV{DISPLAY};
delete $ENV{DISPLAY};
sub cfg ($command, $timeout = 15) {
    PXDE::Session::Config->new(window_manager => [$^X, '-e', 'sleep 60'],
        service_command => $command, startup_timeout => $timeout,
        shutdown_timeout => 5)
}
my $ready = 0;
my $s = PXDE::Session->new(config => cfg([$service]), on_ready => sub ($session) {
    $ready++;
    ok($session->service_pid, 'service child exists at readiness');
    ok($session->child_pid, 'manager child exists at readiness');
    $session->stop;
});
$s->start;
is($s->state, 'starting', 'not ready just because both children started');
is($s->run, 0, 'headless service starts and stops cleanly');
is($ready, 1, 'service readiness delivered once');
is($s->service_pid, undef, 'service reaped');
is($s->child_pid, undef, 'manager reaped');
ok(!-S "$dir/pxde-service.sock", 'service socket removed');

$s = PXDE::Session->new(config => cfg([$^X, '-e', 'exit 0', '--']));
is($s->run, 1, 'service exit before readiness fails session');
is($s->child_pid, undef, 'manager reaped on service failure');

$s = PXDE::Session->new(config => cfg([$^X, '-e', 'sleep 60', '--'], 0.05));
is($s->run, 1, 'service startup deadline fails session');
is($s->service_pid, undef, 'timed out service reaped');
is($s->child_pid, undef, 'manager reaped on timeout');

$s = PXDE::Session->new(config => cfg([$service]), on_ready => sub ($session) {
    kill 'TERM', $session->service_pid or die $!;
});
is($s->run, 1, 'unexpected service exit after readiness fails session');
is($s->child_pid, undef, 'manager reaped after service exit');

done_testing;
