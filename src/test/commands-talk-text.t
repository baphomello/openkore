#!/usr/bin/env perl
use strict;
use warnings;
no warnings 'once';
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Commands;
use Network;
use Task::TalkNPC;

{
	package Local::TalkTextNet;
	sub getState { Network::IN_GAME() }
}
{
	package Local::TalkTextPlayer;
	sub args { $_[0]{task} }
}

$Globals::net = bless {}, 'Local::TalkTextNet';
my $task = bless {steps => []}, 'Task::TalkNPC';
$Globals::char = bless {task => $task}, 'Local::TalkTextPlayer';
my @errors;
my $in_npc = 1;
{
	no warnings 'redefine';
	local *Commands::error = sub { push @errors, $_[0] };
	local *AI::is = sub { $in_npc && $_[0] eq 'NPC' };
	Commands::run('talk text');
	like(join('', @errors), qr/you must specify a string/i, 'missing text reports the specific diagnostic');
	is_deeply($task->{steps}, [], 'missing text leaves the conversation untouched');
	ok(!exists $task->{error_code}, 'missing text does not set a task error');
	for my $case (
		['talk text hello', 't=hello'],
		['talk text 0', 't=0'],
		['talk text "hello world"', 't=hello world'],
		['talk cont', 'c'],
		['talk no', 'n'],
		['talk num 3', 'd3'],
		['talk resp 0', 'r0'],
	) {
		@errors = (); $task->{steps} = [];
		Commands::run($case->[0]);
		is_deeply($task->{steps}, [$case->[1]], "$case->[0] retains its conversation step");
		is(scalar @errors, 0, "$case->[0] reports no error");
		ok(!exists $task->{error_code}, "$case->[0] leaves task error clear");
	}
	@errors = (); $task->{steps} = [];
	$in_npc = 0;
	Commands::run('talk text');
	like(join('', @errors), qr/not talkning to an npc/i, 'missing conversation retains its existing diagnostic');
	is_deeply($task->{steps}, [], 'missing conversation does not add steps');
}
done_testing();
