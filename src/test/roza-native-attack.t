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
$Globals::net = bless {sent => [], nativeAttackReady => 1}, 'Local::Bridge';
my $sender = bless {}, 'Network::Send::ROza::Client20261207';
my $target = pack('V', 123);
ok($sender->can('sendAction'), 'native sender exposes an action method');
ok($sender->sendAction($target, 0), 'single attack is sent to the client bridge');
ok($sender->sendAction($target, 7), 'continuous attack is sent to the client bridge');
is_deeply($Globals::net->{sent}, [['A', $target . pack('C', 0)], ['A', $target . pack('C', 1)]],
    'attack requests use the native action channel in order');
ok(!$sender->sendAction(pack('V', 0), 0), 'zero target is rejected');
ok(!$sender->sendAction('bad', 0), 'malformed target is rejected');
delete $Globals::net->{nativeAttackReady};
ok(!$sender->sendAction($target, 0), 'a bridge without native attack support is rejected');
is(scalar @{$Globals::net->{sent}}, 2, 'rejected requests never fall back to server packets');
$Globals::masterServer = {serverType => 'other'};
$Globals::net->{nativeAttackReady} = 1;
ok(!$sender->sendAction($target, 0), 'other profiles cannot use this action');
is(scalar @{$Globals::net->{sent}}, 2, 'other profile sends no packet');
done_testing();
