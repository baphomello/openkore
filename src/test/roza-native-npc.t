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
{
    package Local::Npcs;
    sub getByID { return $_[1] eq pack('V', 123) ? {jobID => 4} : undef }
}

$Globals::masterServer = {serverType => 'ROza'};
$Globals::net = bless {sent => [], nativeNpcContactReady => 1, nativeNpcAdvanceReady => 1, nativeNpcCloseReady => 1, nativeNpcChooseReady => 1}, 'Local::Bridge';
$Globals::npcsList = bless {}, 'Local::Npcs';
my $sender = bless {}, 'Network::Send::ROza::Client20261207';
my $id = pack('V', 123);
ok($sender->sendTalk($id), 'NPC contact is sent to the client');
is_deeply($Globals::net->{sent}, [['N', $id . pack('v', 4)]], 'contact uses a typed frame');
ok(!$sender->sendTalk(pack('V', 124)), 'unknown NPC is rejected');
ok($sender->sendTalkContinue($id), 'dialogue continuation is sent to the client');
is_deeply($Globals::net->{sent}[1], ['J', $id], 'continuation uses a typed frame');
ok(!$sender->sendTalkContinue(pack('V', 0)), 'continuation rejects an invalid NPC');
ok($sender->sendTalkResponse($id, 1), 'dialogue choice is sent to the client');
is_deeply($Globals::net->{sent}[2], ['Y', $id . pack('C', 1)], 'choice uses a typed frame');
ok(!$sender->sendTalkResponse($id, 255), 'menu cancellation remains unsupported');
ok($sender->sendTalkCancel($id), 'dialogue close is sent to the client');
is_deeply($Globals::net->{sent}[3], ['Z', $id], 'close uses a typed frame');
ok(!$sender->sendTalkNumber($id, 42), 'unverified numeric input is rejected');
ok(!$sender->sendTalkText($id, 'text'), 'unverified text input is rejected');
delete $Globals::net->{nativeNpcContactReady};
ok(!$sender->sendTalk($id), 'old bridge fails closed');
is(scalar @{$Globals::net->{sent}}, 4, 'unsupported actions never fall back to raw sends');
done_testing();
