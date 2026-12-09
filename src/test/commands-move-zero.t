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

{
	package Local::MoveZeroNet;
	sub getState { Network::IN_GAME() }
}
{
	package Local::MoveZeroField;
	sub baseName { 'test_map' }
	sub isOffMap { 0 }
	sub isWalkable { 1 }
}

$Globals::net = bless {}, 'Local::MoveZeroNet';
$Globals::field = bless {}, 'Local::MoveZeroField';
$Globals::portalsID[5] = 'test-portal';
$Globals::portals{'test-portal'}{pos} = {x => 40, y => 50};
$Globals::portalsID[0] = 'portal-zero';
$Globals::portals{'portal-zero'}{pos} = {x => 20, y => 30};
my (@errors, @routes);
{
	no warnings 'redefine';
	local *Commands::error = sub { push @errors, $_[0] };
	local *Commands::message = sub { };
	local *AI::clear = sub { };
	local *main::ai_route = sub { push @routes, [@_] };
	local *Field::new = sub { return bless {}, 'Local::MoveZeroField' };
	Commands::run('move 5 0');
	is_deeply([@{$routes[0]}[0..2]], ['test_map', 5, 0], 'zero y is treated as a coordinate, not a portal');
	is(scalar @errors, 0, 'valid coordinates produce no error');
	for my $case (
		['move 0 0', ['test_map', 0, 0]],
		['move 0 7', ['test_map', 0, 7]],
		['move 5 7', ['test_map', 5, 7]],
		['move test_map 5 0', ['test_map', 5, 0]],
		['move 5 0 test_map', ['test_map', 5, 0]],
		['move test_map', ['test_map', undef, undef]],
		['move 0', ['test_map', 20, 30]],
		['move 5', ['test_map', 40, 50]],
	) {
		@errors = (); @routes = ();
		Commands::run($case->[0]);
		is(scalar @routes, 1, "$case->[0] queues one route");
		is_deeply([@{$routes[0]}[0..2]], $case->[1], "$case->[0] selects the expected destination");
		is(scalar @errors, 0, "$case->[0] produces no error");
	}
	@errors = (); @routes = ();
	Commands::run('move test_map 5 0 3');
	is_deeply([@{$routes[0]}[0..2]], ['test_map', 5, 0], 'distance form preserves zero coordinate');
	my %options = @{$routes[0]}[3..$#{$routes[0]}];
	is($options{distFromGoal}, 3, 'distance form retains its radius');
	@errors = (); @routes = ();
	Commands::run('move stop');
	is(scalar @routes, 0, 'move stop does not queue a route');
	is(scalar @errors, 0, 'move stop has no error');
}
done_testing();
