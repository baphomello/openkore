#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Commands;
use Network;
use Network::XKore;

{
	package Local::MoveNet;
	sub getState { Network::IN_GAME() }
}
{
	package Local::DisconnectedNet;
	sub getState { Network::NOT_CONNECTED() }
}
{
	package Local::BlockedNet;
	sub getState { Network::IN_GAME() }
	sub syntheticSendAllowed { 0 }
}
{
	package Local::AllowedNet;
	sub getState { Network::IN_GAME() }
	sub syntheticSendAllowed { 1 }
}
{
	package Local::ActualXKore;
	use base 'Network::XKore';
	sub getState { Network::IN_GAME() }
	sub serverAlive { 1 }
	sub DESTROY { }
}
{
	package Local::MoveField;
	sub baseName { 'prontera' }
	sub isOffMap { $_[1] == 999 }
	sub isWalkable { $_[1] != 998 }
}

$Globals::net = bless {}, 'Local::MoveNet';
$Globals::field = undef;
my (@errors, @routes, @messages, @cleared);
{
	no warnings 'redefine';
	local *Commands::error = sub { push @errors, @_ };
	local *Commands::message = sub { push @messages, $_[0] };
	local *main::ai_route = sub { push @routes, [@_] };
	local *AI::clear = sub { push @cleared, [@_] };
	local *Field::new = sub {
		my ($class, %args) = @_;
		FileNotFoundException->throw('missing test field') if $args{name} eq 'missing_map';
		return bless {}, 'Local::MoveField';
	};
	my $ok = eval { Commands::cmdMove('move', '127 250'); 1 };
	ok($ok, 'move coordinates survives missing current field') or diag($@);
	like(join('', @errors), qr/current map/i, 'reports that current map data is unavailable');
	is(scalar @routes, 0, 'does not queue a route');
	@errors = ();
	$Globals::portalsID[1] = 'portal-id';
	$Globals::portals{'portal-id'}{pos} = {x => 42, y => 61};
	$ok = eval { Commands::cmdMove('move', '1'); 1 };
	ok($ok, 'move to an existing portal survives missing current field') or diag($@);
	like(join('', @errors), qr/current map/i, 'reports missing map for portal');
	is(scalar @routes, 0, 'does not queue portal route');
	@errors = ();
	$ok = eval { Commands::cmdMove('move', '2'); 1 };
	ok($ok, 'invalid portal remains handled without current field');
	like(join('', @errors), qr/no portals exist/i, 'preserves invalid portal error');
	@errors = ();
	$ok = eval { Commands::cmdMove('move', 'stop'); 1 };
	ok($ok, 'move stop remains available without current field');
	like(join('', @messages), qr/stopped all movement/i, 'move stop reports success');
	ok(@cleared > 0, 'move stop clears movement');
	$Globals::maps_lut{'prontera.rsw'} = 'Prontera';
	@messages = ();
	$ok = eval { Commands::cmdMove('move', 'prontera 4 5'); 1 };
	ok($ok, 'explicit map remains supported without current field') or diag($@);
	is_deeply([@{$routes[-1]}[0..2]], ['prontera', 4, 5], 'explicit map queues expected route');
	@routes = ();
	$Globals::field = bless {}, 'Local::MoveField';
	$ok = eval { Commands::cmdMove('move', '4 5'); 1 };
	ok($ok, 'coordinate movement remains supported with a loaded field');
	is_deeply([@{$routes[-1]}[0..2]], ['prontera', 4, 5], 'coordinates route from current field');
	@routes = ();
	$ok = eval { Commands::cmdMove('move', '1'); 1 };
	ok($ok, 'portal movement remains supported with a loaded field');
	is_deeply([@{$routes[-1]}[0..2]], ['prontera', 42, 61], 'portal routes to its coordinates');
	@routes = ();
	@errors = ();
	Commands::cmdMove('move', '999 2');
	like(join('', @errors), qr/off the map/i, 'out-of-bounds coordinates remain rejected');
	is(scalar @routes, 0, 'out-of-bounds coordinates do not queue a route');
	@errors = ();
	Commands::cmdMove('move', '998 2');
	like(join('', @errors), qr/not walkable/i, 'unwalkable coordinates remain rejected');
	is(scalar @routes, 0, 'unwalkable coordinates do not queue a route');
	@errors = ();
	$Globals::field = undef;
	$ok = eval { Commands::cmdMove('move', ''); 1 };
	ok($ok, 'invalid syntax does not crash without field');
	like(join('', @errors), qr/syntax error/i, 'invalid syntax still reports usage');
	@errors = ();
	$Globals::net = bless {}, 'Local::DisconnectedNet';
	Commands::cmdMove('move', '4 5');
	like(join('', @errors), qr/logged in/i, 'disconnected command still reports login requirement');
	is(scalar @routes, 0, 'disconnected command does not queue a route');
	$Globals::field = bless {}, 'Local::MoveField';
	$Globals::net = bless {}, 'Local::BlockedNet';
	@errors = (); @routes = (); @cleared = ();
	Commands::cmdMove('move', '4 5');
	like(join('', @errors), qr/cannot send.*movement/i, 'blocked sending is explained to the user');
	is(scalar @routes, 0, 'blocked sending does not queue a route');
	is(scalar @cleared, 0, 'blocked sending does not clear existing tasks');
	@errors = (); @messages = (); @cleared = ();
	Commands::cmdMove('move', 'stop');
	like(join('', @messages), qr/stopped all movement/i, 'move stop works when sending is blocked');
	ok(@cleared > 0, 'move stop clears movement when sending is blocked');
	@errors = (); @cleared = ();
	Commands::cmdMove('move', '');
	like(join('', @errors), qr/syntax error/i, 'invalid syntax still reports usage when sending is blocked');
	unlike(join('', @errors), qr/cannot send.*movement/i, 'invalid syntax is not mistaken for blocked movement');
	is(scalar @cleared, 0, 'invalid syntax preserves queue when sending is blocked');
	$Globals::net = bless {}, 'Local::AllowedNet';
	@errors = (); @routes = ();
	Commands::cmdMove('move', '4 5');
	is(scalar @errors, 0, 'allowed sender does not report a block');
	is_deeply([@{$routes[-1]}[0..2]], ['prontera', 4, 5], 'allowed sender queues route normally');
	for my $mode (qw(blocked allowed)) {
		$Globals::net = bless {}, $mode eq 'blocked' ? 'Local::BlockedNet' : 'Local::AllowedNet';
		for my $case (
			['2', qr/no portals exist/i, 'missing portal'],
			['missing_map', qr/map missing_map does not exist/i, 'missing map'],
			['999 2', qr/off the map/i, 'out-of-bounds coordinates'],
			['998 2', qr/not walkable/i, 'unwalkable coordinates'],
		) {
			@errors = (); @routes = (); @cleared = ();
			Commands::cmdMove('move', $case->[0]);
			like(join('', @errors), $case->[1], "$mode $case->[2] retains diagnostic");
			unlike(join('', @errors), qr/cannot send.*movement/i, "$mode $case->[2] is not reported as a send block");
			is(scalar @routes, 0, "$mode $case->[2] queues no route");
			is(scalar @cleared, 0, "$mode $case->[2] preserves queue") if $mode eq 'blocked';
		}
		for my $case (
			['chat', qr/unable to walk while inside a chat room/i],
			['shop', qr/unable to walk while the shop is open/i],
		) {
			$Globals::currentChatRoom = $case->[0] eq 'chat' ? 'room' : '';
			$Globals::shopstarted = $case->[0] eq 'shop' ? 1 : 0;
			@errors = (); @routes = (); @cleared = ();
			Commands::cmdMove('move', '4 5');
			like(join('', @errors), $case->[1], "$mode $case->[0] retains diagnostic");
			is(scalar @routes, 0, "$mode $case->[0] queues no route");
			is(scalar @cleared, 0, "$mode $case->[0] preserves queue") if $mode eq 'blocked';
		}
		$Globals::currentChatRoom = '';
		$Globals::shopstarted = 0;
		for my $command ('prontera', 'prontera 4 5', '4 5 prontera') {
			@errors = (); @routes = (); @cleared = ();
			Commands::cmdMove('move', $command);
			if ($mode eq 'blocked') {
				like(join('', @errors), qr/cannot send.*movement/i, "$mode map form $command reports send block");
				is(scalar @routes, 0, "$mode map form $command does not route");
				is(scalar @cleared, 0, "$mode map form $command preserves queue");
			} else {
				is(scalar @errors, 0, "$mode map form $command has no error");
				is($routes[-1][0], 'prontera', "$mode map form $command routes to map");
				ok(@cleared > 0, "$mode map form $command clears prior route");
			}
		}
		$Globals::field = undef;
		for my $command ('4 5', '1') {
			@errors = (); @routes = (); @cleared = ();
			Commands::cmdMove('move', $command);
			like(join('', @errors), qr/current map/i, "$mode $command reports missing current field");
			unlike(join('', @errors), qr/cannot send.*movement/i, "$mode $command does not mask missing field");
			is(scalar @routes, 0, "$mode $command queues no route without field");
			is(scalar @cleared, 0, "$mode $command preserves queue without field") if $mode eq 'blocked';
		}
		$Globals::field = bless {}, 'Local::MoveField';
		@errors = (); @routes = (); @cleared = ();
		Commands::cmdMove('move', '1');
		if ($mode eq 'blocked') {
			like(join('', @errors), qr/cannot send.*movement/i, 'blocked valid portal reports send block');
			is(scalar @routes, 0, 'blocked valid portal does not route');
			is(scalar @cleared, 0, 'blocked valid portal preserves queue');
		} else {
			is(scalar @errors, 0, 'allowed valid portal has no error');
			is_deeply([@{$routes[-1]}[0..2]], ['prontera', 42, 61], 'allowed valid portal routes');
		}
	}
	for my $profile (qw(ROza ZeroAmericas ROla Zero)) {
		$Globals::masterServer = {serverType => $profile};
		$Globals::net = bless {nativeMoveReady => 1}, 'Local::ActualXKore';
		@errors = (); @routes = (); @cleared = ();
		Commands::cmdMove('move', '4 5');
		is(scalar @errors, 0, "$profile permits movement through its supported path");
		is_deeply([@{$routes[-1]}[0..2]], ['prontera', 4, 5], "$profile queues route normally");
	}
	$Globals::masterServer = {serverType => 'ROza'};
	$Globals::net = bless {}, 'Local::ActualXKore';
	@errors = (); @routes = (); @cleared = ();
	Commands::cmdMove('move', '4 5');
	like(join('', @errors), qr/cannot send.*movement/i, 'ROza without native capability fails closed');
	is(scalar @routes, 0, 'ROza without native capability queues no route');
}
done_testing();
