#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use File::Spec;
use File::Find qw(find);
use Globals;
use Commands;
use Network;

{ package Local::FieldResolutionNet; sub getState { Network::IN_GAME() } }

my $root = tempdir(CLEANUP => 1);
my $custom = File::Spec->catdir($root, 'custom');
my $server = File::Spec->catdir($root, 'server');
mkdir $custom or die $!;
mkdir $server or die $!;
my $fixture = File::Spec->catfile($RealBin, '..', '..', 'fields', 'iz_ac01_a.fld2.gz');
for my $item ([$root, 'source'], [$root, 'defaultfield'], [$custom, 'customfield'], [$server, 'serverfield']) {
	copy($fixture, File::Spec->catfile($item->[0], "$item->[1].fld2.gz")) or die $!;
}
$Settings::fields_folder = $root;
$Globals::net = bless {}, 'Local::FieldResolutionNet';
$Globals::field = undef;
$Globals::masterServer = { field_alias => 'source', field_missingalias => 'missing_source', fields_folder => $server };
$Globals::mapAlias_lut{'tablealias'} = 'source';
Field::clearFileCache();
my (@errors, @routes);
sub files_in_root {
	my @files;
	find({no_chdir => 1, wanted => sub { push @files, $File::Find::name if -f $_ }}, $root);
	return [sort @files];
}
{
	no warnings 'redefine';
	local *Commands::error = sub { push @errors, @_ };
	local *Commands::message = sub {};
	local *AI::clear = sub {};
	local *main::ai_route = sub { push @routes, [@_] };
	for my $name (qw(alias tablealias customfield serverfield defaultfield)) {
		@errors = (); @routes = ();
		my $ok = eval { Commands::cmdMove('move', $name); 1 };
		ok($ok, "$name does not crash") or diag($@);
		is_deeply(\@errors, [], "$name is accepted");
		is($routes[0][0], $name, "$name queues the named map");
	}
	delete $Globals::masterServer->{fields_folder};
	$Globals::masterServer->{fieldsFolder} = $server;
	@errors = (); @routes = ();
	Commands::cmdMove('move', 'serverfield');
	is_deeply(\@errors, [], 'camel-case server fields folder is accepted');
	is($routes[0][0], 'serverfield', 'camel-case server folder queues route');
	my $aliased_field = Field->new(name => 'alias', loadWeightMap => 0);
	my ($x, $y);
	for my $yy (0 .. $aliased_field->height - 1) {
		for my $xx (0 .. $aliased_field->width - 1) {
			if ($aliased_field->isWalkable($xx, $yy)) { ($x, $y) = ($xx, $yy); last; }
		}
		last if defined $x;
	}
	ok(defined $x, 'fixture has a walkable coordinate');
	@errors = (); @routes = ();
	Commands::cmdMove('move', "$x $y alias");
	is_deeply(\@errors, [], 'coordinates on aliased map are accepted');
	is_deeply([@{$routes[0]}[0..2]], ['alias', $x, $y], 'coordinates route to aliased map');
	@errors = (); @routes = ();
	my $before_missing = files_in_root();
	Commands::cmdMove('move', 'does_not_exist');
	like(join('', @errors), qr/Map does_not_exist does not exist/, 'unknown map retains useful error');
	is(scalar @routes, 0, 'unknown map does not queue route');
	is_deeply(files_in_root(), $before_missing, 'unknown map creates no field or weight files');
	@errors = ();
	$Globals::maps_lut{'known_missing.rsw'} = 'Known';
	Commands::cmdMove('move', 'known_missing');
	like(join('', @errors), qr/Cannot load field known_missing/, 'known map without field reports load error');
	@errors = (); @routes = ();
	Commands::cmdMove('move', 'missingalias');
	like(join('', @errors), qr/Map missingalias does not exist/, 'missing alias source reports unavailable map');
	is(scalar @routes, 0, 'missing alias source does not queue route');
	{
		local *Field::new = sub { die "unexpected field error\n" };
		$Globals::maps_lut{'throwing.rsw'} = 'Known';
		my $ok = eval { Commands::cmdMove('move', 'throwing'); 1 };
		ok(!$ok, 'unexpected field error is not swallowed');
		like($@, qr/unexpected field error/, 'unexpected field error propagates');
	}
	{
		local *Field::new = sub { IOException->throw('simulated I/O error') };
		@errors = ();
		my $ok = eval { Commands::cmdMove('move', 'ioerror'); 1 };
		ok($ok, 'I/O error is handled without crash');
		like(join('', @errors), qr/Cannot load field ioerror.*simulated I\/O error/s, 'I/O error remains visible');
	}
}
done_testing();
