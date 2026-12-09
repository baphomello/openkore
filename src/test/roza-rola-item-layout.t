#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Globals;
use FileParsers;
use Settings;
use Misc;
use Network::Receive;

{
	package Local::ItemReceiver;
	sub item_appeared { $_[0]{last} = $_[1] }
}

my %servers;
FileParsers::parseSectionedFile("$RealBin/../../tables/servers.txt", \%servers);
my (%receivers, %packets);

for my $case (
	['ROza', 'ROza', 22, 'v a4 v v C v v C C v C v', 0x1234],
	['Latam - ROla: Freya/Nidhogg/Yggdrasil', 'ROla', 24, 'v a4 V v C v v C C v C v', 0x11234],
) {
	my ($entry, $type, $expected_len, $format, $item_id) = @$case;
	$Globals::masterServer = $servers{$entry};
	Settings::setTablesFolders("$RealBin/../../tables");
	Settings::addTablesFolders($servers{$entry}{addTableFolders});
	FileParsers::parseRecvpackets(Settings::getTableFilename('recvpackets.txt'), \%Globals::rpackets);
	my $receiver = Network::Receive->create(undef, $type);
	my $callback = bless {}, 'Local::ItemReceiver';
	my $packet = pack($format, 0x0ADD, 'ITEM', $item_id, 4, 1, 127, 250, 3, 5, 2, 1, 7);
	$receivers{$type} = $receiver;
	$packets{$type} = $packet;
	is(length($packet), $expected_len, "$type fixture has the profile's expected length");
	{
		no warnings 'redefine';
		local *Misc::checkValidity = sub {};
		$receiver->parse($packet, $callback);
	}
	my $item = $callback->{last};
	ok($item, "$type dispatches an item appearance");
	is($item->{ID}, 'ITEM', "$type preserves the item actor ID");
	is($item->{nameID}, $item_id, "$type reads the item ID using its profile layout");
	is_deeply([@{$item}{qw(x y)}], [127, 250], "$type reads the item position");
	is($item->{amount}, 2, "$type reads the item amount");
}

{
	no warnings 'redefine';
	local *Misc::checkValidity = sub {};
	my $callback = bless {}, 'Local::ItemReceiver';
	$receivers{ROla}->parse($packets{ROza}, $callback);
	isnt($callback->{last}{x}, 127, 'ROla layout does not preserve ROza fixture position');
}

done_testing();
