#!/usr/bin/env perl
use strict;
use warnings;
no warnings 'once';
use FindBin qw($RealBin);
use lib "$RealBin/..", "$RealBin/../deps";
use Test::More;
use Network::Send;
use Network::XKore;
use Network;
use Globals;

{
	package Local::XKore;
	use base 'Network::XKore';
	sub serverAlive { !$_[0]->{dead} }
	sub getState { Network::IN_GAME() }
}
{
	package Local::Socket;
	sub send { push @{$_[0]->{sent}}, $_[1]; return length $_[1] }
}
{
	package Local::OtherNetwork;
	sub serverAlive { 1 }
	sub serverSend { push @{$_[0]->{sent}}, $_[1] }
	sub getState { Network::IN_GAME() }
}

$Globals::masterServer = { serverType => 'ZeroAmericas' };
my $socket = bless {sent => []}, 'Local::Socket';
my $network = bless {client => $socket}, 'Local::XKore';
my $sender = bless {
	net => $network,
	packet_lut => {map_login => '0072'},
	encryption => {crypt_key => 17, crypt_key_1 => 17, crypt_key_2 => 3, crypt_key_3 => 5},
}, 'Network::Send';
my $message = pack('v C3', 0x0085, 1, 2, 3);

$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 17, 'blocked send does not advance encryption state');
is(scalar @{$socket->{sent}}, 0, 'blocked send does not reach network');

my $native = pack('v C3', 0x1234, 4, 5, 6);
my $native_frame = 'S' . pack('v', length $native) . $native;
$network->sendRawToServer($native);
is_deeply($socket->{sent}, [$native_frame], 'pre-map native traffic passes unchanged');

$network->{zeroAmericasTransparent} = 1;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 17, 'map-mode synthetic send does not advance encryption state');
is(scalar @{$socket->{sent}}, 1, 'map-mode synthetic send does not reach network');
$network->sendRawToServer($native);
is_deeply($socket->{sent}, [$native_frame, $native_frame], 'map-mode native traffic passes unchanged');
is($sender->{encryption}{crypt_key}, 17, 'native forwarding does not mutate the sender key');

$Globals::masterServer = { serverType => 'ROza' };
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 17, 'ROza blocks the send before advancing encryption');
is(scalar @{$socket->{sent}}, 2, 'ROza does not send the synthetic packet');

delete $network->{zeroAmericasTransparent};
$Globals::masterServer = { serverType => 'Zero' };
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 88, 'other XKore profiles keep their existing send behavior');
is(scalar @{$socket->{sent}}, 3, 'other XKore profiles continue to send');

my $other = bless {sent => []}, 'Local::OtherNetwork';
$sender->{net} = $other;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 443, 'transports without the optional guard still advance encryption');
is(scalar @{$other->{sent}}, 1, 'transports without the optional guard still send');

$sender->{net} = $network;
$Globals::masterServer = undef;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 2218, 'unset server profile preserves existing XKore send behavior');
is(scalar @{$socket->{sent}}, 4, 'unset server profile does not reject a send');

$network->{dead} = 1;
$sender->sendToServer($message);
is($sender->{encryption}{crypt_key}, 2218, 'disconnected transport does not advance encryption');
is(scalar @{$socket->{sent}}, 4, 'disconnected transport does not send');

for my $profile (qw(ROza ZeroAmericas ROla)) {
	$Globals::masterServer = { serverType => $profile };
	$Globals::messageSender = undef;
	ok(!$network->isZeroAmericasMapLogin($message), "$profile handles an absent sender");
	ok(!defined($Globals::messageSender), "$profile does not create an absent sender");

	my $missing_table = {};
	$Globals::messageSender = $missing_table;
	ok(!$network->isZeroAmericasMapLogin($message), "$profile handles an absent packet table");
	is($Globals::messageSender, $missing_table, "$profile retains the sender reference");
	is_deeply($missing_table, {}, "$profile does not create a packet table");

	$Globals::messageSender = { packet_lut => { map_login => '1234' } };
	ok($network->isZeroAmericasMapLogin(pack('v', 0x1234)), "$profile recognizes a configured map login");
}

done_testing();
