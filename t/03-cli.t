use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use JSON::PP ();
my $dir = tempdir(CLEANUP => 1);
local $ENV{XDG_CONFIG_HOME} = $dir;
local $ENV{DISPLAY};
delete $ENV{DISPLAY};
my $path = "$dir/config.json";
my $marker = "$dir/ran";
open my $fh, '>', $path or die $!;
print {$fh} JSON::PP->new->encode({window_manager => [
    $^X, '-e', 'open my $f, ">", $ARGV[0] or die $!; close $f; exit 3', $marker
]});
close $fh or die $!;
sub cli (@args) {
    open my $out, '-|', $^X, '-Ilib', 'bin/pxde-session', @args or die $!;
    local $/;
    my $text = <$out>;
    close $out;
    return ($? >> 8, $text // '');
}
my ($code, $text) = cli('--config', $path);
is($code, 0, 'check by default');
ok(JSON::PP->new->decode($text)->{window_manager}, 'prints JSON');
ok(!-e $marker, 'check did not spawn');
($code, $text) = cli('--run');
is($code, 2, 'run needs explicit config');
($code, $text) = cli('--config', $path, '--run');
is($code, 3, 'returns mock exit status');
ok(-e $marker, 'mock ran');
($code, $text) = cli('--version');
like($text, qr/0\.001/, 'version');
done_testing;
