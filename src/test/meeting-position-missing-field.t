use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Misc;

local $Globals::field = undef;
my $actor = { pos => {x => 10, y => 10}, pos_to => {x => 10, y => 10} };
my $target = { pos => {x => 12, y => 10}, pos_to => {x => 12, y => 10}, time_move => time };
my ($position, $error);
eval { $position = Misc::meetingPosition($actor, 1, $target, 1); 1 } or $error = $@;
ok(!$error, 'a missing field does not crash attack route planning') or diag($error);
ok(!defined($position), 'no route position is produced without map data');
done_testing();
