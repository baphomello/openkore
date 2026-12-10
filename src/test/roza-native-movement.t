use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Network::XKore;
use Network::Send::ROza::Client20261207;

{
    package Local::Bridge;
    use base 'Network::XKore';
    sub serverAlive { 1 }
    sub _writeFrame { push @{$_[0]{sent}}, [$_[1], $_[2]]; return 1 }
    sub DESTROY { }
}

$Globals::masterServer = {serverType => 'ROza'};
$Globals::net = bless {sent => [], nativeMoveReady => 1}, 'Local::Bridge';
my $sender = bless {}, 'Network::Send::ROza::Client20261207';
ok($sender->sendMove(128, 246), 'move is sent to the client bridge');
is_deeply($Globals::net->{sent}, [['M', pack('v2', 128, 246)]],
    'move becomes one native request, not a server packet');
ok(!$sender->sendMove(1024, 246), 'invalid coordinates are refused');
is(scalar @{$Globals::net->{sent}}, 1, 'invalid move does not reach the bridge');
$Globals::masterServer = {serverType => 'other'};
ok(!$sender->sendMove(128, 246), 'other profiles cannot use the ROza sender');
is(scalar @{$Globals::net->{sent}}, 1, 'refusal has no network fallback');
$Globals::masterServer = {serverType => 'ROza'};
delete $Globals::net->{nativeMoveReady};
ok(!$sender->sendMove(128, 246), 'a bridge without the native capability is refused');
is(scalar @{$Globals::net->{sent}}, 1, 'no packet is sent to an older bridge');
done_testing();
