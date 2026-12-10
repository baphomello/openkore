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
use Settings;

{
	package Local::ROzaSocket;
	sub send { push @{$_[0]{sent}}, $_[1]; return length $_[1] }
}
{
	package Local::ROzaNetwork;
	use base 'Network::XKore';
	sub serverAlive { 1 }
	sub DESTROY { }
}

for my $profile (qw(ROza ZeroAmericas)) {
	$Globals::masterServer = { serverType => $profile };
	my $receive = Network::Receive->create(undef, $profile);
	my $send = Network::Send->create(undef, $profile);
	isa_ok($receive, 'Network::Receive::ROza::Client20261207', "$profile receive");
	isa_ok($send, 'Network::Send::ROza::Client20261207', "$profile send");
	is($receive->{packet_list}{'0000'}[0], 'zero_americas_idle', "$profile idle handler");
	is($receive->{packet_list}{'0BC9'}[0], 'zero_americas_passthrough', "$profile passthrough handler");
	my $network = bless {}, 'Network::XKore';
	ok(!$network->syntheticSendAllowed, "$profile blocks synthetic sends outside native actions");
	ok(!$network->shouldForwardParsedServerData, "$profile disables parsed-data forwarding");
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
my @oldFolders = Settings::getTablesFolders();
my $oldMaster = $Globals::masterServer;
my $oldSender = $Globals::messageSender;
for my $entry ('ROza', 'PoringPedia - Zero Americas (XKore)') {
	Settings::setTablesFolders("$RealBin/../../tables");
	Settings::addTablesFolders($servers{$entry}{addTableFolders});
	like(Settings::getTableFilename('recvpackets.txt'), qr{[\\/]kRO[\\/]ZeroAmericas[\\/]recvpackets\.txt\z}, "$entry resolves the shared specific table");
	like(Settings::getTableFilename('quests.txt'), qr{[\\/]kRO[\\/]Zero[\\/]quests\.txt\z}, "$entry falls back to the Zero table");
	like(Settings::getTableFilename('itemsdescriptions.txt'), qr{[\\/]kRO[\\/]itemsdescriptions\.txt\z}, "$entry falls back to the kRO table");
	ok(!defined Settings::getTableFilename('roza-table-that-does-not-exist.txt'), "$entry leaves missing tables unresolved");
	$Globals::masterServer = $servers{$entry};
	$Globals::messageSender = Network::Send->create(undef, $servers{$entry}{serverType});
	is($Globals::messageSender->{packet_lut}{map_login}, '07EC', "$entry loads the inherited map-login mapping");
	my $network = bless {}, 'Network::XKore';
	ok($network->isZeroAmericasMapLogin(pack('v', 0x0436)), "$entry recognizes the native map-login fallback");
}
$Globals::masterServer = $oldMaster;
$Globals::messageSender = $oldSender;
Settings::setTablesFolders(@oldFolders);

Plugins::load("$RealBin/../../plugins/zeroAmericasXKore/zeroAmericasXKore.pl");
$Globals::config{XKore} = 1;
for my $profile ('ROza', 'ZeroAmericas', 'ROla', 'Zero') {
	$Globals::masterServer = {serverType => $profile};
	$Globals::messageSender = {packet_lut => {map_login => '0072'}, encryption => {crypt_key => 99, crypt_key_1 => 17, crypt_key_3 => 1}};
	my $expected = $profile eq 'ROza' || $profile eq 'ZeroAmericas' ? 17 : 99;
	my $packet = pack('v', 0x0436);
	Plugins::callHook('Network::serverSend/pre', {msg => \$packet});
	is($Globals::messageSender->{encryption}{crypt_key}, $expected, "$profile bridge retains map-login policy");
	$packet = pack('v', 0x0072);
	Plugins::callHook('Network::serverSend/pre', {msg => \$packet});
	is($Globals::messageSender->{encryption}{crypt_key}, $expected, "$profile bridge scopes configured login");
}
$Globals::masterServer = undef;
$Globals::messageSender = {packet_lut => {map_login => '0072'}, encryption => {crypt_key => 99, crypt_key_1 => 17, crypt_key_3 => 1}};
my $packet = pack('v', 0x0072);
Plugins::callHook('Network::serverSend/pre', {msg => \$packet});
is($Globals::messageSender->{encryption}{crypt_key}, 99, 'bridge ignores an absent server profile');
for my $profile (qw(ROza ZeroAmericas)) {
	$Globals::masterServer = {serverType => $profile};
	$Globals::messageSender = undef;
	Plugins::callHook('Network::serverSend/pre', {msg => \$packet});
	ok(!defined($Globals::messageSender), "$profile bridge preserves an absent sender");
	for my $mode (0, 2) {
		$Globals::config{XKore} = $mode;
		$Globals::messageSender = {packet_lut => {map_login => '0072'}, encryption => {crypt_key => 99, crypt_key_1 => 17, crypt_key_3 => 1}};
		Plugins::callHook('Network::serverSend/pre', {msg => \$packet});
		is($Globals::messageSender->{encryption}{crypt_key}, 99, "$profile bridge ignores XKore mode $mode");
	}
}
$Globals::config{XKore} = 1;
my $calls = 0;
my $spy = Plugins::addHook('Network::serverSend/pre', sub { $calls++ });
for my $profile ('ROza', 'ZeroAmericas', 'ROla', 'Zero') {
	$Globals::masterServer = {serverType => $profile};
	$Globals::messageSender = {packet_lut => {map_login => '0072'}, encryption => {crypt_key => 99, crypt_key_1 => 17, crypt_key_3 => 1}};
	my $socket = bless {sent => []}, 'Local::ROzaSocket';
	my $network = bless {client => $socket}, 'Local::ROzaNetwork';
	$calls = 0;
	$network->serverSend(pack('v', 0x0072));
	my $allowed = $profile ne 'ROza' && $profile ne 'ZeroAmericas';
	is($calls, $allowed ? 1 : 0, "$profile actual send path hook policy");
	is(scalar @{$socket->{sent}}, $allowed ? 1 : 0, "$profile actual send path socket policy");
	my $expected_key = 99;
	is($Globals::messageSender->{encryption}{crypt_key}, $expected_key, "$profile actual send path key policy");
}
Plugins::delHook($spy);
Plugins::unload('zeroAmericasXKore');
done_testing();
