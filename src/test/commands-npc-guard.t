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
use Network::XKore;

{
	package Local::GuardedNet;
	sub getState { Network::IN_GAME() }
	sub syntheticSendAllowed { 0 }
}
{
	package Local::AllowedNet;
	sub getState { Network::IN_GAME() }
	sub syntheticSendAllowed { 1 }
}
{
	package Local::PlainNet;
	sub getState { Network::IN_GAME() }
}
{
	package Local::XKoreNet;
	use base 'Network::XKore';
	sub getState { Network::IN_GAME() }
	sub serverAlive { 1 }
	sub DESTROY { }
}
{
	package Local::NPC;
	sub name { 'Guide' }
}
{
	package Local::NPCList;
	sub get { $_[1] == 0 ? $_[0]{npc} : undef }
	sub getByName { $_[1] eq 'Guide' ? $_[0]{npc} : undef }
}
{
	package Local::Player;
	sub args { $_[0]{task} }
}
{
	package Local::Task;
	sub addSteps { push @{$_[0]{steps}}, $_[1] }
}

my $npc = bless {nameID => 123, binID => 0}, 'Local::NPC';
$Globals::npcsList = bless {npc => $npc}, 'Local::NPCList';
my $current_task = bless {steps => []}, 'Local::Task';
$Globals::char = bless {task => $current_task}, 'Local::Player';
my (@errors, @messages, @queue, @clear, @coordinates);
my $in_npc = 0;
{
	no warnings 'redefine';
	local *Commands::error = sub { push @errors, join '', @_ };
	local *Commands::message = sub { push @messages, join '', @_ };
	local *Commands::getNPCName = sub { 'Guide' };
	local *AI::queue = sub { push @queue, [@_] };
	local *AI::clear = sub { push @clear, [@_] };
	local *AI::is = sub { $in_npc && $_[0] eq 'NPC' };
	local *Task::TalkNPC::new = sub { bless {}, 'Local::Task' };
	local *main::ai_talkNPC = sub { push @coordinates, [@_] };

	$Globals::net = bless {}, 'Local::GuardedNet';
	Commands::cmdTalk('talk', '0');
	like(join('', @errors), qr/outgoing.*disabled/i, 'blocked talk explains why');
	is(scalar @queue, 0, 'blocked talk does not queue an NPC task');
	is(scalar @clear, 0, 'blocked talk does not clear the current route');

	@errors = ();
	Commands::cmdTalk('talk', '999');
	like(join('', @errors), qr/npc not found/i, 'invalid NPC retains its error');
	@errors = ();
	Commands::cmdTalk('talk', '');
	like(join('', @errors), qr/syntax error/i, 'invalid talk retains syntax error');

	$in_npc = 1;
	@errors = ();
	Commands::cmdTalk('talk', 'cont');
	like(join('', @errors), qr/outgoing.*disabled/i, 'blocked continuation explains why');
	is_deeply($current_task->{steps}, [], 'blocked continuation does not change the conversation');
	@errors = ();
	Commands::cmdTalk('talk', 'no');
	is(pop @{$current_task->{steps}}, 'n', 'talk no adds the existing n step');
	is(scalar @errors, 0, 'adding the n step is not blocked');

	$Globals::talk{responses} = ['Hello'];
	$Globals::talk{ID} = 'npc';
	@errors = ();
	@messages = ();
	Commands::cmdTalk('talk', 'resp');
	like(join('', @messages), qr/Hello/, 'reading response choices remains available');
	is(scalar @errors, 0, 'reading response choices is not blocked');
	$Globals::net = undef;
	@errors = ();
	Commands::cmdTalk('talk', 'resp');
	like(join('', @errors), qr/logged in/i, 'response listing without connection retains its login error');
	$Globals::net = bless {}, 'Local::GuardedNet';
	$in_npc = 0;

	for my $case (
		['ID_123 c', 'NPC by ID'],
		['"Guide" c', 'NPC by name'],
		['12 34 c', 'NPC by coordinates'],
	) {
		@errors = (); @queue = (); @coordinates = (); @messages = ();
		Commands::cmdTalkNPC('talknpc', $case->[0]);
		like(join('', @errors), qr/outgoing.*disabled/i, "$case->[1] reports blocked sending");
		is(scalar @queue + scalar @coordinates, 0, "$case->[1] does not queue or route");
		unlike(join('', @messages), qr/talking to npc/i, "$case->[1] does not claim conversation started");
	}
	@errors = ();
	Commands::cmdTalkNPC('talknpc', 'bad syntax');
	like(join('', @errors), qr/syntax error/i, 'invalid talknpc retains syntax error');
	@errors = ();
	Commands::cmdTalkNPC('talknpc', '"Missing" c');
	like(join('', @errors), qr/not found/i, 'unknown NPC name retains its error');

	for my $net_class (qw(Local::AllowedNet Local::PlainNet)) {
		$Globals::net = bless {}, $net_class;
		@errors = (); @queue = (); @clear = ();
		Commands::cmdTalk('talk', '0');
		is(scalar @queue, 1, "$net_class starts a talk normally");
		is(scalar @clear, 1, "$net_class clears route normally");
		is(scalar @errors, 0, "$net_class does not report a block");
		for my $case ('ID_123 c', '"Guide" c') {
			@queue = (); @errors = ();
			Commands::cmdTalkNPC('talknpc', $case);
			is(scalar @queue, 1, "$net_class queues talknpc $case");
			is(scalar @errors, 0, "$net_class has no error for talknpc $case");
		}
		@coordinates = (); @errors = ();
		Commands::cmdTalkNPC('talknpc', '12 34 c');
		is_deeply($coordinates[-1], ['12', '34', 'c'], "$net_class routes to NPC normally");
		is(scalar @errors, 0, "$net_class has no coordinate error");
		$in_npc = 1; @errors = ();
		Commands::cmdTalk('talk', 'cont');
		is(pop @{$current_task->{steps}}, 'c', "$net_class adds conversation steps");
		is(scalar @errors, 0, "$net_class has no continuation error");
		$in_npc = 0;
	}

	$Globals::net = bless {nativeNpcContactReady => 1}, 'Local::XKoreNet';
	for my $profile (qw(ROza ZeroAmericas ROla Zero)) {
		$Globals::masterServer = {serverType => $profile};
		@queue = (); @errors = (); @clear = ();
		Commands::cmdTalk('talk', '0');
		my $blocked = 0;
		is(scalar @queue, $blocked ? 0 : 1, "$profile talk respects its real transport policy");
		is(scalar @clear, $blocked ? 0 : 1, "$profile preserves route clearing policy");
		is(scalar @errors, $blocked ? 1 : 0, "$profile reports block only when applicable");
	}
	$Globals::masterServer = {serverType => 'ROza'};
	$Globals::net = bless {}, 'Local::XKoreNet';
	@queue = (); @errors = (); @clear = ();
	Commands::cmdTalk('talk', '0');
	is(scalar @queue, 0, 'ROza without native NPC contact queues no talk');
	like(join('', @errors), qr/outgoing actions are disabled/i, 'missing native NPC capability reports a block');
}
done_testing();
