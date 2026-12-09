#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use Commands;
use Network;

{
	package Local::MoveNet;
	sub getState { Network::IN_GAME() }
}
{
	package Local::DisconnectedNet;
	sub getState { Network::NOT_CONNECTED() }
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
	local *Field::new = sub { bless {}, 'Local::MoveField' };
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
}
done_testing();
