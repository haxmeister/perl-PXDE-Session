package PXDE::Session;
use v5.36;
use Carp qw(croak);
use POSIX qw(SIGTERM SIGKILL SIGINT);
use Scalar::Util qw(blessed);
use Linux::Event 0.120;
use Linux::Event::Loop;
use Linux::Event::Kernel::Process;
use Linux::Event::Kernel::Signal;
use Linux::Event::Kernel::Timer;
use PXDE::Session::Config;

our $VERSION = '0.001';

sub new ($class, %option) {
    my $config = delete($option{config}) // PXDE::Session::Config->new;
    croak 'config must be a PXDE::Session::Config object'
        unless blessed($config) && $config->isa('PXDE::Session::Config');
    croak 'Unknown option: ' . join(', ', sort keys %option) if %option;
    return bless {
        config => $config, state => 'new', status => undef,
        loop => Linux::Event::Loop->new,
    }, $class;
}

sub state ($self) { return $self->{state} }
sub status ($self) { return $self->{status} }
sub loop ($self) { return $self->{loop} }
sub child_pid ($self) { return $self->{child} ? $self->{child}->pid : undef }

sub start ($self) {
    croak 'Session can only be started once' unless $self->{state} eq 'new';
    $self->{state} = 'starting';
    my $ok = eval {
        $self->{signal} = Linux::Event::Kernel::Signal->new(
            loop => $self->{loop}, signals => [SIGINT, SIGTERM],
            on_signal => sub ($watch, $number, $count) { $self->stop },
        );
        $self->{child} = Linux::Event::Kernel::Process->spawn(
            loop => $self->{loop},
            command => $self->{config}->window_manager,
            stdin => 'null',
            on_exit => sub ($process) {
                my $code = $process->exit_code;
                my $sig = $process->term_signal;
                my $requested = $self->{state} eq 'stopping';
                my $status = $requested ? 0
                    : defined($code) ? $code : defined($sig) ? 128 + $sig : 1;
                delete $self->{child};
                $self->_finish($status);
            },
        );
        $self->{state} = 'running';
        1;
    };
    if (!$ok) {
        my $error = $@;
        $self->_finish(1);
        die $error;
    }
    return $self;
}

sub run ($self) {
    $self->start if $self->{state} eq 'new';
    $self->{loop}->run if $self->{state} ne 'stopped';
    croak 'Session loop stopped before the child exited'
        unless $self->{state} eq 'stopped';
    return $self->{status};
}

sub _send ($self, $number) {
    my $child = $self->{child} or return;
    # The child may have exited just before the signal was sent.
    # Its exit event still owns reaping and final cleanup.
    eval { $child->signal($number); 1 }
        or warn "Could not signal session child: $@";
    return;
}

sub stop ($self) {
    return $self if $self->{state} eq 'stopping' || $self->{state} eq 'stopped';
    if ($self->{state} eq 'new') {
        $self->{state} = 'stopped';
        $self->{status} = 0;
        return $self;
    }
    $self->{state} = 'stopping';
    $self->_send(SIGTERM);
    $self->{deadline} = Linux::Event::Kernel::Timer->new(
        loop => $self->{loop}, after => $self->{config}->shutdown_timeout,
        on_timer => sub ($timer) {
            delete $self->{deadline};
            $self->_send(SIGKILL);
        },
    );
    return $self;
}

sub _finish ($self, $status) {
    if (my $timer = delete $self->{deadline}) { $timer->cancel }
    if (my $signal = delete $self->{signal}) { $signal->cancel }
    $self->{state} = 'stopped';
    $self->{status} = $status;
    $self->{loop}->stop;
    return;
}

1;

__END__

=head1 NAME

PXDE::Session - Start and supervise a PXDE desktop session

=head1 SYNOPSIS

  use PXDE::Session;
  use PXDE::Session::Config;

  # A safe example that does not use your desktop.
  my $config = PXDE::Session::Config->new(
      window_manager => [$^X, '-e', 'exit 0'],
  );
  my $session = PXDE::Session->new(config => $config);
  exit $session->run;

=head1 DESCRIPTION

This is the first part of the PXDE session manager. It starts one
foreground program and waits for it to exit. The planned default is
XFWM4. Use a mock program for now, not your running desktop.

Linux::Event watches the child and handles SIGINT and SIGTERM.
There is no polling loop, extra thread, GTK, GLib or RmlUi.
The child inherits the current environment and output streams.
Its standard input is connected to /dev/null.

=head1 METHODS

=head2 new(config => $config)

Make a session with its own event loop. No program is started yet.
The config object is optional. See L<PXDE::Session::Config>.

=head2 start

Start the configured program and set up signal handling. Returns the
session. A session can only be started once. Startup errors are raised
and leave the session stopped with status 1.

=head2 run

Start the session if needed and run its loop until the child exits.
Return the child's exit code, or 128 plus its signal number. A requested
shutdown returns 0 once the child has been collected.

=head2 stop

Ask the child to exit with SIGTERM. If it is still alive after the
configured delay, send SIGKILL. Keep the loop running until the child
exits. Calling stop again is safe. Calling it before start closes the
unused session without starting a child.

=head2 state

Return new, starting, running, stopping or stopped. Running means the
child was started, not that it is ready to serve an X11 desktop.

=head2 status

Return the final exit code, or undef before the session stops.

=head2 child_pid

Return the managed child's PID, or undef when there is no child.

=head2 loop

Return the session's Linux::Event loop. You may add timers or other
event sources. Do not stop the loop directly while a child is alive.
Use the session's stop method instead.

=head1 LIMITS

Only the direct child is managed. It must stay in the foreground.
This checkpoint does not check X11 ownership or readiness, manage
descendants, restart programs, start the shared service or panel,
or install a display manager entry.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
