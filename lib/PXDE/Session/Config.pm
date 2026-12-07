package PXDE::Session::Config;
use v5.36;
use Carp qw(croak);
use JSON::PP ();
use File::Spec ();

our $VERSION = '0.001';

sub default_path ($class) {
    my $base = $ENV{XDG_CONFIG_HOME};
    if (!defined($base) || !File::Spec->file_name_is_absolute($base)) {
        my $home = $ENV{HOME};
        croak 'HOME must be an absolute path' unless defined($home)
            && File::Spec->file_name_is_absolute($home);
        $base = File::Spec->catdir($home, '.config');
    }
    return File::Spec->catfile($base, 'pxde', 'session.json');
}

sub new ($class, %option) {
    my %config = (
        window_manager => ['xfwm4'],
        shutdown_timeout => 5,
        startup_timeout => 10,
        x11 => 0,
        %option,
    );
    croak 'Unknown setting: ' . join(', ', sort grep {
        $_ ne 'window_manager' && $_ ne 'shutdown_timeout' && $_ ne 'startup_timeout' && $_ ne 'x11'
    } keys %config) if keys(%config) != 4;
    my $cmd = $config{window_manager};
    croak 'window_manager must be a nonempty array of command arguments'
        unless ref($cmd) eq 'ARRAY' && @$cmd;
    my @cmd;
    for my $arg (@$cmd) {
        croak 'Command arguments must be defined strings without NUL'
            if !defined($arg) || ref($arg) || $arg =~ /\0/;
        my $copy = "$arg";
        utf8::downgrade($copy, 1)
            or croak 'Command arguments must be byte strings';
        push @cmd, $copy;
    }
    croak 'Window manager executable cannot be empty' if $cmd[0] eq '';
    my $timeout = $config{shutdown_timeout};
    croak 'shutdown_timeout must be a number from 0.01 to 60 seconds'
        unless defined($timeout) && !ref($timeout)
            && $timeout =~ /\A\d+(?:\.\d+)?\z/
            && $timeout >= 0.01 && $timeout <= 60;
    my $startup = $config{startup_timeout};
    croak 'startup_timeout must be a number from 0.01 to 60 seconds'
        unless defined($startup) && !ref($startup)
            && $startup =~ /\A\d+(?:\.\d+)?\z/
            && $startup >= 0.01 && $startup <= 60;
    my $x11 = $config{x11};
    $x11 = $x11 ? 1 : 0 if JSON::PP::is_bool($x11);
    croak 'x11 must be true, false, 1 or 0'
        unless defined($x11) && !ref($x11) && $x11 =~ /\A[01]\z/;
    return bless { window_manager => \@cmd, shutdown_timeout => 0 + $timeout,
        startup_timeout => 0 + $startup, x11 => 0 + $x11 }, $class;
}

sub load ($class, $path) {
    open my $fh, '<:raw', $path or croak "Cannot open $path: $!";
    my $bytes = '';
    while (1) {
        my $n = read($fh, my $chunk, 8192);
        croak "Cannot read $path: $!" unless defined $n;
        last unless $n;
        $bytes .= $chunk;
        croak "Configuration exceeds 64 KiB: $path" if length($bytes) > 65_536;
    }
    close $fh or croak "Cannot close $path: $!";
    my $data = eval { JSON::PP->new->utf8->decode($bytes) };
    croak "Invalid JSON in $path: $@" if $@;
    croak "Configuration in $path must be a JSON object" unless ref($data) eq 'HASH';
    return $class->new(%$data);
}

sub window_manager ($self) { return [@{$self->{window_manager}}] }
sub shutdown_timeout ($self) { return $self->{shutdown_timeout} }
sub startup_timeout ($self) { return $self->{startup_timeout} }
sub x11 ($self) { return $self->{x11} }
sub as_hash ($self) {
    return { window_manager => $self->window_manager,
             shutdown_timeout => $self->shutdown_timeout, startup_timeout => $self->startup_timeout,
             x11 => $self->x11 };
}

1;

__END__

=head1 NAME

PXDE::Session::Config - Read and check session settings

=head1 SYNOPSIS

  use PXDE::Session::Config;
  my $config = PXDE::Session::Config->new(
      window_manager => ['xfwm4'],
      shutdown_timeout => 5,
  );
  my $from_file = PXDE::Session::Config->load('/tmp/session.json');

=head1 DESCRIPTION

This class holds the settings for a PXDE session. It does not start
programs or connect to X11. Bad or unknown settings raise an error.
The file must be a UTF-8 JSON object no larger than 64 KiB.

=head1 METHODS

=head2 new

Build settings from named arguments. C<window_manager> is a list of
command arguments. It defaults to C<['xfwm4']>. No shell is used.
Arguments must fit in byte strings. The command name cannot be empty.

C<shutdown_timeout> is the time in seconds to wait after asking a
child to stop. It defaults to 5 and must be between 0.01 and 60.

C<x11> defaults to 0 for mock process tests. Set it to 1 for an X11
session. C<startup_timeout> defaults to 10 seconds and must be between
0.01 and 60. It limits the wait for the window manager to become ready.

=head2 load($path)

Read settings from the given file. Missing files and bad JSON are errors.
Missing settings use their defaults.

=head2 default_path

Return the session.json path in the pxde folder under XDG_CONFIG_HOME.
If that variable is missing or relative, use ~/.config instead.

=head2 window_manager

Return a copy of the command argument list.

=head2 shutdown_timeout

Return the shutdown delay in seconds.

=head2 x11

Return whether X11 readiness checks are enabled.

=head2 startup_timeout

Return the startup deadline in seconds.

=head2 as_hash

Return a copy of the settings as a hash reference.

=head1 LICENSE

MIT. See the LICENSE file.

=cut
