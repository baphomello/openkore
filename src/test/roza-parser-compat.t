#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Misc;
use Globals;
use Network;
use Network::XKore;
use Network::PacketParser;
use Network::MessageTokenizer;
use Plugins;

{
	package Local::ParserNetwork;
	use base 'Network::XKore';
	sub getState { $_[0]{state} }
	sub version { $_[0]{version} }
	sub DESTROY { }
}
{
	package Local::OtherNetwork;
	sub getState { $_[0]{state} }
	sub version { $_[0]{version} }
}
{
	package Local::ParserFixture;
	use base 'Network::PacketParser';
	sub parse_pre { }
	sub willMangle { 0 }
	sub parse { $_[0]{calls}++; return {RAW_MSG => $_[1], mangle => 2} }
	sub unknownMessage { $_[0]{unknown}++ }
}
{
	package Local::RealParser;
	use base 'Network::PacketParser';
	sub fixture { $_[0]{calls}++ }
}

sub exercise {
	my (%case) = @_;
	my $old_master = $Globals::masterServer;
	my $old_net = $Globals::net;
	$Globals::masterServer = defined $case{profile} ? {serverType => $case{profile}} : undef;
	$Globals::net = $case{no_net} ? undef : bless {
		version => $case{version} // 1,
		state => $case{state} // Network::IN_GAME_BUT_UNINITIALIZED(),
		uninitializedCharacter => $case{uninitialized} // 1,
	}, $case{without_profile_method} ? 'Local::OtherNetwork' : 'Local::ParserNetwork';
	my $parser = bless {hook_prefix => $case{prefix}, bytesProcessed => 0, calls => 0, unknown => 0}, 'Local::ParserFixture';
	my %lengths = $case{unknown} ? () : ('0100' => {length => 2});
	my $tokenizer = Network::MessageTokenizer->new(\%lengths);
	my $packet = pack('v', 0x0100);
	$tokenizer->add($packet);
	my @output = $parser->process($tokenizer, $parser);
	$Globals::net = $old_net;
	$Globals::masterServer = $old_master;
	return ($parser, \@output, $packet);
}

for my $profile (qw(ROla Zero kRO ROza ZeroAmericas)) {
	for my $prefix ('Network::Receive', 'Network::ClientReceive') {
		my $parses = ($profile eq 'ROza' || $profile eq 'ZeroAmericas') && $prefix eq 'Network::Receive';
		my ($parser, $output, $packet) = exercise(profile => $profile, prefix => $prefix);
		is($parser->{calls}, $parses ? 1 : 0, "$profile $prefix parse policy during uninitialized XKore");
		is_deeply($output, $parses ? [] : [$packet], "$profile $prefix forward/drop policy");
	}
}

for my $case (
	{profile => 'ROla', prefix => 'Network::Receive', state => Network::IN_GAME()},
	{profile => 'ROla', prefix => 'Network::Receive', uninitialized => 0},
	{profile => 'ROla', prefix => 'Network::Receive', version => 2},
	{profile => 'ROla', prefix => 'Network::Receive', no_net => 1},
) {
	my ($parser, $output) = exercise(%$case);
	is($parser->{calls}, 1, 'normal parse outside the uninitialized XKore condition');
	is_deeply($output, [], 'normal parse retains drop behavior');
}

for my $profile ('ROla', 'ROza') {
	my ($parser, $output, $packet) = exercise(profile => $profile, prefix => 'Network::Receive', unknown => 1);
	is($parser->{unknown}, $profile eq 'ROza' ? 1 : 0, "$profile unknown-packet dispatch policy");
	is_deeply($output, [$packet], "$profile unknown packet remains forwarded");
}

for my $profile ('ROla', undef, '') {
	my ($parser, $output, $packet) = exercise(profile => $profile, prefix => 'Network::Receive');
	is($parser->{calls}, 0, 'uninitialized non-ROza or unset profile retains master bypass');
	is_deeply($output, [$packet], 'uninitialized non-ROza or unset profile forwards its packet');
}
{
	my ($parser, $output, $packet) = exercise(profile => 'ROza', prefix => 'Network::Receive', without_profile_method => 1);
	is($parser->{calls}, 0, 'network without profile method retains the master bypass');
	is_deeply($output, [$packet], 'network without profile method forwards its packet');
}

for my $profile ('ROla', 'ROza', 'ZeroAmericas') {
	my $old_master = $Globals::masterServer;
	my $old_net = $Globals::net;
	$Globals::masterServer = {serverType => $profile};
	$Globals::net = bless {version => 1, state => Network::IN_GAME_BUT_UNINITIALIZED(), uninitializedCharacter => 1}, 'Local::ParserNetwork';
	my $parser = bless {hook_prefix => 'Network::Receive', bytesProcessed => 0, calls => 0, packet_list => {'0100' => ['fixture']}}, 'Local::RealParser';
	my %lengths = ('0100' => {length => 2});
	my $tokenizer = Network::MessageTokenizer->new(\%lengths);
	my $packet = pack('v', 0x0100);
	$tokenizer->add($packet);
	my $hook_calls = 0;
	my $hook = Plugins::addHook('packet_pre/fixture', sub { $_[1]{mangle} = 2; $hook_calls++ });
	no warnings 'redefine';
	local *Misc::checkValidity = sub { 1 };
	my @output = $parser->process($tokenizer, $parser);
	Plugins::delHook($hook);
	$Globals::net = $old_net;
	$Globals::masterServer = $old_master;
	my $parsed = $profile ne 'ROla';
	is($hook_calls, $parsed ? 1 : 0, "$profile real packet hook policy");
	is($parser->{calls}, $parsed ? 1 : 0, "$profile real handler policy");
	is_deeply(\@output, $parsed ? [] : [$packet], "$profile real hook drop policy");
}
done_testing();
