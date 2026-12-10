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
$Globals::net = bless {sent => [], nativeSkillReady => 1}, 'Local::Bridge';
my $sender = bless {}, 'Network::Send::ROza::Client20261207';
my $target = pack('V', 123);
ok($sender->sendSkillUse(5, 1, $target), 'targeted skill is sent to the client');
ok($sender->sendSkillUseLoc(6, 2, 128, 246), 'ground skill is sent to the client');
is_deeply($Globals::net->{sent}, [
    ['T', pack('v2', 5, 1) . $target], ['G', pack('v4', 6, 2, 128, 246)]
], 'skill requests use typed frames, never server packets');
ok(!$sender->sendSkillUse(5, 1, pack('V', 0)), 'invalid target is rejected');
ok(!$sender->sendSkillUse(10000, 1, $target), 'client target-selection commands are rejected');
for my $special (125, 220, 264, 2564) {
    ok(!$sender->sendSkillUseLoc($special, 1, 128, 246), 'ground skill requiring extra data is rejected');
}
ok(!$sender->sendSkillUseLoc(6, 1, 1024, 0), 'invalid cell is rejected');
ok(!$sender->sendSkillUseLocInfo(125, 1, 128, 246, 'hello'), 'text-bearing skill is rejected');
delete $Globals::net->{nativeSkillReady};
ok(!$sender->sendSkillUse(5, 1, $target), 'older bridge fails closed');
is(scalar @{$Globals::net->{sent}}, 2, 'rejections have no raw network fallback');
done_testing();
