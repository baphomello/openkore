#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Misc;
use Globals;
use Network::Receive;
use Network::Send;
use Network::XKore;
use FileParsers;

for my $profile (qw(ROza ZeroAmericas)) {
	$Globals::masterServer = { serverType => $profile };
	my $receive = Network::Receive->create(undef, $profile);
	my $send = Network::Send->create(undef, $profile);
	isa_ok($receive, 'Network::Receive::ROza::Client20261207', "$profile receive");
	isa_ok($send, 'Network::Send::ROza::Client20261207', "$profile send");
	is($receive->{packet_list}{'0000'}[0], 'zero_americas_idle', "$profile idle handler");
	is($receive->{packet_list}{'0BC9'}[0], 'zero_americas_passthrough', "$profile passthrough handler");
	my $network = bless {}, 'Network::XKore';
	ok(!$network->syntheticSendAllowed, "$profile blocks synthetic sends");
	ok(!$network->shouldForwardParsedServerData, "$profile forwards received data only once");
	$Globals::messageSender = {packet_lut => {map_login => '0072'}};
	ok($network->isZeroAmericasMapLogin(pack('v', 0x0436)), "$profile recognizes map login fallback");
}

for my $profile ('ROla', 'Zero', '') {
	$Globals::masterServer = { serverType => $profile };
	my $network = bless {}, 'Network::XKore';
	ok($network->syntheticSendAllowed, "$profile retains synthetic send policy");
	ok($network->shouldForwardParsedServerData, "$profile retains parsed-data forwarding policy");
	$Globals::messageSender = {packet_lut => {map_login => '0072'}};
	ok(!$network->isZeroAmericasMapLogin(pack('v', 0x0436)), "$profile does not use ROza map fallback");
}

my %servers;
FileParsers::parseSectionedFile("$RealBin/../../tables/servers.txt", \%servers);
is($servers{'ROza'}{serverType}, 'ROza', 'canonical server entry uses ROza profile');
is($servers{'PoringPedia - Zero Americas (XKore)'}{serverType}, 'ZeroAmericas', 'legacy server entry remains usable');
is($servers{'ROza'}{addTableFolders}, $servers{'PoringPedia - Zero Americas (XKore)'}{addTableFolders}, 'both entries use the same receive table');

Plugins::load("$RealBin/../../plugins/zeroAmericasXKore/zeroAmericasXKore.pl");
$Globals::config{XKore} = 1;
for my $profile ('ROza', 'ZeroAmericas', 'ROla') {
	$Globals::masterServer = {serverType => $profile};
	$Globals::messageSender = {packet_lut => {map_login => '0072'}, encryption => {crypt_key => 99, crypt_key_1 => 17, crypt_key_3 => 1}};
	my $packet = pack('v', 0x0436);
	Plugins::callHook('Network::serverSend/pre', {msg => \$packet});
	is($Globals::messageSender->{encryption}{crypt_key}, $profile eq 'ROla' ? 99 : 17, "$profile bridge retains map-login policy");
	$packet = pack('v', 0x0072);
	Plugins::callHook('Network::serverSend/pre', {msg => \$packet});
	is($Globals::messageSender->{encryption}{crypt_key}, 17, "$profile bridge recognizes configured login");
}
Plugins::unload('zeroAmericasXKore');
done_testing();
